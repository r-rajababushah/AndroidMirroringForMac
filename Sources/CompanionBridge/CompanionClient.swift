import ADBKit
import Foundation
import MirroringCore

public protocol CompanionClientDelegate: AnyObject, Sendable {
    func companionClient(_ client: CompanionClient, didReceiveNotification item: AndroidNotificationItem)
    func companionClient(_ client: CompanionClient, didRemoveNotification id: String)
    func companionClient(_ client: CompanionClient, didReceiveApps apps: [AndroidAppEntry])
    func companionClient(_ client: CompanionClient, didReceiveTelemetry telemetry: CompanionTelemetry)
    func companionClient(_ client: CompanionClient, didDisconnect error: MirroringError?)
}

/// Authenticated client communicating with `AndroidCompanion` over `adb forward localabstract:android_mirroring_companion`.
public final class CompanionClient: @unchecked Sendable {
    public weak var delegate: CompanionClientDelegate?

    private let adb: ADBManager
    private let diagnostics: DiagnosticsManager
    private let stateLock = NSLock()
    private var fd: Int32 = -1
    private var forwardPort: UInt16 = 0
    private var activeSerial: String = ""
    private var isConnected = false
    private let writeQueue = DispatchQueue(label: "com.androidmirroring.companion.write", qos: .utility)
    private let readQueue = DispatchQueue(label: "com.androidmirroring.companion.read", qos: .utility)

    public init(adb: ADBManager = .shared, diagnostics: DiagnosticsManager = .shared) {
        self.adb = adb
        self.diagnostics = diagnostics
    }

    public static func resolveCompanionAPKURL(
        bundle: Bundle = .main,
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let res = bundle.resourceURL {
            candidates.append(res.appendingPathComponent("AndroidCompanion.apk"))
        }
        candidates.append(URL(fileURLWithPath: workingDirectory).appendingPathComponent("AndroidCompanion/build/out/AndroidCompanion.apk"))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    public func installCompanion(on serial: String) async throws {
        guard let apkURL = Self.resolveCompanionAPKURL() else {
            throw MirroringError.insufficientPermissions(detail: "AndroidCompanion.apk not built yet. Run Scripts/build_companion.sh.")
        }
        try await adb.installAPK(serial: serial, apkURL: apkURL)
        _ = try? await adb.shell(serial: serial, arguments: [
            "am", "start", "-n", "com.androidmirroring.companion/.MainActivity"
        ], timeoutSeconds: 8)
    }

    public func connect(device: AndroidDevice, pairingTokenHex: String) async throws {
        let validSerial = try PathValidator.validateADBSerial(device.serial)
        let port = try allocatePort()
        try await adb.forward(
            serial: validSerial,
            local: "tcp:\(port)",
            remote: "localabstract:\(CompanionBridgeVersion.abstractSocketName)"
        )

        let sock = try connectLoopback(port: port)
        do {
            // 1. Read hello + server nonce
            let helloPayload = try readSingleFrame(fd: sock)
            let helloEvent = try CompanionProtocolCodec.parseEvent(from: helloPayload)
            guard case let .hello(_, serverNonce) = helloEvent, serverNonce.count >= 16 else {
                throw MirroringError.protocolMismatch(expected: "companion hello", actual: "invalid hello")
            }

            // 2. Send HMAC proof + client nonce
            let clientNonce = CompanionProtocolCodec.generateRandomHex(byteCount: 16)
            let clientHmac = try CompanionProtocolCodec.computeHmacSha256Hex(secretHex: pairingTokenHex, message: serverNonce)
            let authFrame = try CompanionProtocolCodec.encodeFrame([
                "type": "auth",
                "hmac": clientHmac,
                "clientNonce": clientNonce,
            ])
            try writeAll(fd: sock, data: authFrame)

            // 3. Verify server mutual auth proof
            let respPayload = try readSingleFrame(fd: sock)
            let respEvent = try CompanionProtocolCodec.parseEvent(from: respPayload)
            guard case let .authOK(serverProof, _) = respEvent else {
                throw MirroringError.insufficientPermissions(detail: "Companion token mismatch. Check token in Android Companion app.")
            }
            let expectedProof = try CompanionProtocolCodec.computeHmacSha256Hex(secretHex: pairingTokenHex, message: clientNonce)
            guard serverProof.lowercased() == expectedProof.lowercased() else {
                throw MirroringError.insufficientPermissions(detail: "Companion server HMAC verification failed.")
            }

            // Persist token securely in macOS Keychain after successful handshake
            try? await KeychainManager.shared.saveSecret(Data(pairingTokenHex.utf8), forAccount: "companion.\(device.id)")

            stateLock.withLock {
                self.fd = sock
                self.forwardPort = port
                self.activeSerial = validSerial
                self.isConnected = true
            }
            startReadLoop(fd: sock)
            sendCommand(["type": "list_apps", "requestId": UUID().uuidString])
            sendCommand(["type": "get_telemetry", "requestId": UUID().uuidString])
            await diagnostics.log(.info, category: "Companion", "Authenticated Companion bridge for \(device.displayName)")
        } catch {
            Darwin.close(sock)
            await adb.removeForward(serial: validSerial, local: "tcp:\(port)")
            throw error
        }
    }

    public func disconnect() async {
        let (sock, port, serial) = stateLock.withLock { () -> (Int32, UInt16, String) in
            let s = fd
            let p = forwardPort
            let ser = activeSerial
            fd = -1
            forwardPort = 0
            activeSerial = ""
            isConnected = false
            return (s, p, ser)
        }
        if sock >= 0 {
            Darwin.shutdown(sock, SHUT_RDWR)
            Darwin.close(sock)
        }
        if !serial.isEmpty && port > 0 {
            await adb.removeForward(serial: serial, local: "tcp:\(port)")
        }
    }

    public func requestAppsList() {
        sendCommand(["type": "list_apps", "requestId": UUID().uuidString])
    }

    public func requestTelemetry() {
        sendCommand(["type": "get_telemetry", "requestId": UUID().uuidString])
    }

    public func openApp(packageName: String) {
        guard PathValidator.isValidPackageName(packageName) else { return }
        sendCommand(["type": "open_app", "packageName": packageName])
    }

    public func dismissNotification(id: String) {
        guard !id.isEmpty else { return }
        sendCommand(["type": "dismiss_notification", "id": id])
    }

    private func sendCommand(_ json: [String: Any]) {
        guard let frame = try? CompanionProtocolCodec.encodeFrame(json) else { return }
        writeQueue.async { [weak self] in
            guard let self else { return }
            let sock = self.stateLock.withLock { self.fd }
            guard sock >= 0 else { return }
            try? self.writeAll(fd: sock, data: frame)
        }
    }

    private func startReadLoop(fd: Int32) {
        readQueue.async { [weak self] in
            guard let self else { return }
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 16384)
            while self.stateLock.withLock({ self.isConnected && self.fd == fd }) {
                let n = Darwin.recv(fd, &chunk, chunk.count, 0)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    break
                }
                buffer.append(contentsOf: chunk[0..<n])
                do {
                    extractLoop: while true {
                        switch try CompanionProtocolCodec.extractFrame(from: buffer) {
                        case .needMoreBytes:
                            break extractLoop
                        case let .frame(payload, consumed):
                            buffer.removeFirst(consumed)
                            let event = try CompanionProtocolCodec.parseEvent(from: payload)
                            self.dispatchEvent(event)
                        }
                    }
                } catch {
                    break
                }
            }
            if self.stateLock.withLock({ self.isConnected }) {
                self.delegate?.companionClient(self, didDisconnect: .wifiInterrupted)
            }
        }
    }

    private func dispatchEvent(_ event: CompanionIncomingEvent) {
        switch event {
        case .notificationPosted(let item):
            delegate?.companionClient(self, didReceiveNotification: item)
        case .notificationRemoved(let id):
            delegate?.companionClient(self, didRemoveNotification: id)
        case .appsList(_, let apps):
            delegate?.companionClient(self, didReceiveApps: apps)
        case .telemetry(let telemetry):
            delegate?.companionClient(self, didReceiveTelemetry: telemetry)
        default:
            break
        }
    }

    private func allocatePort() throws -> UInt16 {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { throw MirroringError.connectionTimeout(endpoint: "companion socket") }
        defer { Darwin.close(sock) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(sock, $0, &len) }
        }
        return UInt16(bigEndian: bound.sin_port)
    }

    private func connectLoopback(port: UInt16) throws -> Int32 {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { throw MirroringError.connectionTimeout(endpoint: "127.0.0.1:\(port)") }
        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard res == 0 else {
            Darwin.close(sock)
            throw MirroringError.connectionTimeout(endpoint: "Companion service not running on device")
        }
        return sock
    }

    private func readSingleFrame(fd: Int32) throws -> Data {
        let hdr = try readExact(fd: fd, count: 4)
        let len = Int((UInt32(hdr[0]) << 24) | (UInt32(hdr[1]) << 16) | (UInt32(hdr[2]) << 8) | UInt32(hdr[3]))
        guard len > 0, len <= CompanionBridgeVersion.maxFrameBytes else {
            throw MirroringError.protocolMismatch(expected: "valid companion frame", actual: "\(len)")
        }
        return try readExact(fd: fd, count: len)
    }

    private func readExact(fd: Int32, count: Int) throws -> Data {
        var data = Data(count: count)
        var readSoFar = 0
        while readSoFar < count {
            let n = data.withUnsafeMutableBytes { ptr in
                Darwin.recv(fd, ptr.baseAddress!.advanced(by: readSoFar), count - readSoFar, 0)
            }
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                throw MirroringError.wifiInterrupted
            }
            readSoFar += n
        }
        return data
    }

    private func writeAll(fd: Int32, data: Data) throws {
        var sent = 0
        while sent < data.count {
            let n = data.withUnsafeBytes { ptr in
                Darwin.send(fd, ptr.baseAddress!.advanced(by: sent), data.count - sent, 0)
            }
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                throw MirroringError.wifiInterrupted
            }
            sent += n
        }
    }
}
