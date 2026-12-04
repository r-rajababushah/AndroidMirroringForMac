import Foundation
import MirroringCore

/// Lightweight POSIX localhost TCP socket helpers with `TCP_NODELAY` & `SO_NOSIGPIPE`
/// for deterministic, low-latency scrcpy socket streams off the UI thread.
public final class BSDSocket: @unchecked Sendable {
    public private(set) var fd: Int32
    private let lock = NSLock()

    public init(fd: Int32) {
        self.fd = fd
        configureSocketOptions(fd: fd)
    }

    deinit {
        close()
    }

    private func configureSocketOptions(fd: Int32) {
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func connectLoopback(port: UInt16, timeoutSeconds: TimeInterval = 5.0) throws -> BSDSocket {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw MirroringError.connectionTimeout(endpoint: "127.0.0.1:\(port)")
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            let res = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sPtr in
                    Darwin.connect(sock, sPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if res == 0 {
                return BSDSocket(fd: sock)
            }
            usleep(25_000)
        }
        Darwin.close(sock)
        throw MirroringError.connectionTimeout(endpoint: "127.0.0.1:\(port)")
    }

    public func readExact(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var buffer = Data(count: count)
        var totalRead = 0
        while totalRead < count {
            let currentFD = currentDescriptor()
            guard currentFD >= 0 else {
                throw MirroringError.wifiInterrupted
            }
            let n = buffer.withUnsafeMutableBytes { rawPtr -> Int in
                guard let base = rawPtr.baseAddress else { return -1 }
                return Darwin.recv(currentFD, base.advanced(by: totalRead), count - totalRead, 0)
            }
            if n > 0 {
                totalRead += n
            } else if n == 0 {
                throw MirroringError.wifiInterrupted
            } else {
                if errno == EINTR { continue }
                throw MirroringError.wifiInterrupted
            }
        }
        return buffer
    }

    public func readAvailable(maxBytes: Int = 65536) throws -> Data {
        let currentFD = currentDescriptor()
        guard currentFD >= 0 else {
            throw MirroringError.wifiInterrupted
        }
        var buffer = Data(count: maxBytes)
        let n = buffer.withUnsafeMutableBytes { rawPtr -> Int in
            guard let base = rawPtr.baseAddress else { return -1 }
            return Darwin.recv(currentFD, base, maxBytes, 0)
        }
        if n > 0 {
            buffer.count = n
            return buffer
        } else if n == 0 {
            throw MirroringError.wifiInterrupted
        } else {
            if errno == EINTR { return Data() }
            throw MirroringError.wifiInterrupted
        }
    }

    public func writeAll(_ data: Data) throws {
        guard !data.isEmpty else { return }
        var totalSent = 0
        while totalSent < data.count {
            let currentFD = currentDescriptor()
            guard currentFD >= 0 else {
                throw MirroringError.wifiInterrupted
            }
            let n = data.withUnsafeBytes { rawPtr -> Int in
                guard let base = rawPtr.baseAddress else { return -1 }
                return Darwin.send(currentFD, base.advanced(by: totalSent), data.count - totalSent, 0)
            }
            if n > 0 {
                totalSent += n
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                throw MirroringError.wifiInterrupted
            }
        }
    }

    private func currentDescriptor() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return fd
    }

    public func close() {
        lock.lock()
        let current = fd
        fd = -1
        lock.unlock()
        if current >= 0 {
            Darwin.shutdown(current, SHUT_RDWR)
            Darwin.close(current)
        }
    }
}

/// Loopback TCP server socket listening on `127.0.0.1:0` (ephemeral free port) for `adb reverse` tunnels.
public final class BSDTCPListener: @unchecked Sendable {
    private var fd: Int32
    public let port: UInt16

    public init() throws {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else {
            throw MirroringError.processFailed(command: "socket", exitCode: errno, stderr: "Failed to allocate TCP socket")
        }
        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sPtr in
                Darwin.bind(sock, sPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            let err = errno
            Darwin.close(sock)
            throw MirroringError.processFailed(command: "bind", exitCode: err, stderr: "Failed to bind loopback socket")
        }
        guard Darwin.listen(sock, 8) == 0 else {
            let err = errno
            Darwin.close(sock)
            throw MirroringError.processFailed(command: "listen", exitCode: err, stderr: "Failed to listen on loopback socket")
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sPtr in
                Darwin.getsockname(sock, sPtr, &len)
            }
        }
        guard nameRes == 0 else {
            let err = errno
            Darwin.close(sock)
            throw MirroringError.processFailed(command: "getsockname", exitCode: err, stderr: "Failed to inspect bound port")
        }

        self.fd = sock
        self.port = UInt16(bigEndian: boundAddr.sin_port)
    }

    deinit {
        close()
    }

    public func accept(timeoutSeconds: TimeInterval = 12.0) throws -> BSDSocket {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let timeoutMs = Int32(timeoutSeconds * 1000.0)
        let pollResult = Darwin.poll(&pfd, 1, timeoutMs)
        guard pollResult > 0 else {
            throw MirroringError.connectionTimeout(endpoint: "127.0.0.1:\(port) (scrcpy socket accept)")
        }
        let clientFD = Darwin.accept(fd, nil, nil)
        guard clientFD >= 0 else {
            throw MirroringError.wifiInterrupted
        }
        return BSDSocket(fd: clientFD)
    }

    public func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }
}
