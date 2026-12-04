import CryptoKit
import Foundation
import MirroringCore

public struct RemoteFileEntry: Identifiable, Hashable, Sendable {
    public var id: String { fullPath }
    public let name: String
    public let fullPath: String
    public let isDirectory: Bool
    public let sizeBytes: Int64
}

/// Manages multi-file and directory transfers between macOS and Android with progress, cancellation, retry, and SHA-256 verification.
@MainActor
public final class FileTransferManager: ObservableObject {
    @Published public private(set) var items: [FileTransferItem] = []

    private let adb: ADBManager
    private let diagnostics: DiagnosticsManager
    private var activeTasks: [UUID: Task<Void, Never>] = [:]

    public var onScanAndroidFile: ((String) -> Void)?

    public init(adb: ADBManager = .shared, diagnostics: DiagnosticsManager = .shared) {
        self.adb = adb
        self.diagnostics = diagnostics
    }

    public func enqueueUpload(urls: [URL], serial: String, androidDestinationDir: String) {
        let targetDir: String
        do {
            targetDir = try PathValidator.sanitizeAndroidDestinationDirectory(androidDestinationDir)
        } catch {
            return
        }

        for url in urls {
            let safeName: String
            do {
                safeName = try PathValidator.sanitizeFilename(url.lastPathComponent)
            } catch {
                continue
            }

            // Never silently push or install APKs as hidden background installs; allow file transfer to Downloads clearly.
            let totalBytes = Self.computeLocalSize(url: url)
            let remotePath = "\(targetDir)/\(safeName)"
            let item = FileTransferItem(
                direction: .macToAndroid,
                sourcePath: url.path,
                destinationPath: remotePath,
                fileName: safeName,
                totalBytes: totalBytes
            )
            items.insert(item, at: 0)
            startTransfer(itemID: item.id, serial: serial)
        }
    }

    public func enqueueDownload(remotePath: String, isDirectory: Bool, serial: String, localDirectoryURL: URL) {
        let name: String
        do {
            let rawName = URL(fileURLWithPath: remotePath).lastPathComponent
            name = try PathValidator.sanitizeFilename(rawName)
        } catch {
            return
        }

        do {
            try FileManager.default.createDirectory(at: localDirectoryURL, withIntermediateDirectories: true)
            let destURL = try PathValidator.safeLocalDestinationURL(forRemoteFilename: name, inDirectory: localDirectoryURL)
            let item = FileTransferItem(
                direction: .androidToMac,
                sourcePath: remotePath,
                destinationPath: destURL.path,
                fileName: name,
                totalBytes: isDirectory ? 0 : 0
            )
            items.insert(item, at: 0)
            startTransfer(itemID: item.id, serial: serial)
        } catch {
            return
        }
    }

    public func cancelTransfer(id: UUID) {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        updateItem(id: id) { $0.status = .cancelled }
    }

    public func retryTransfer(id: UUID, serial: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard item.status.isTerminal else { return }
        updateItem(id: id) {
            $0.status = .queued
            $0.transferredBytes = 0
            $0.bytesPerSecond = 0
            $0.sha256Verified = nil
        }
        startTransfer(itemID: id, serial: serial)
    }

    public func clearCompleted() {
        items.removeAll { $0.status.isTerminal }
    }

    public func listAndroidDirectory(serial: String, directoryPath: String) async throws -> [RemoteFileEntry] {
        let cleanDir = try PathValidator.sanitizeAndroidDestinationDirectory(directoryPath)
        let res = try await adb.shell(serial: serial, arguments: ["ls", "-1p", cleanDir], timeoutSeconds: 8)
        guard res.exitCode == 0 else {
            throw MirroringError.processFailed(command: "ls", exitCode: res.exitCode, stderr: res.stderr)
        }
        var entries: [RemoteFileEntry] = []
        for raw in res.stdout.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let isDir = line.hasSuffix("/")
            let cleanName = isDir ? String(line.dropLast()) : line
            guard (try? PathValidator.sanitizeFilename(cleanName)) != nil else { continue }
            entries.append(RemoteFileEntry(
                name: cleanName,
                fullPath: "\(cleanDir)/\(cleanName)",
                isDirectory: isDir,
                sizeBytes: 0
            ))
        }
        return entries.sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
    }

    private func startTransfer(itemID: UUID, serial: String) {
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performTransfer(itemID: itemID, serial: serial)
        }
        activeTasks[itemID] = task
    }

    private func performTransfer(itemID: UUID, serial: String) async {
        guard let item = items.first(where: { $0.id == itemID }) else { return }
        updateItem(id: itemID) { $0.status = .transferring }
        let start = CFAbsoluteTimeGetCurrent()

        do {
            switch item.direction {
            case .macToAndroid:
                let parentDir = URL(fileURLWithPath: item.destinationPath).deletingLastPathComponent().path
                _ = try? await adb.shell(serial: serial, arguments: ["mkdir", "-p", parentDir], timeoutSeconds: 8)

                // Handle duplicate remote filenames cleanly when pushing single files
                var finalDest = item.destinationPath
                var isDirObj: ObjCBool = false
                let isDir = FileManager.default.fileExists(atPath: item.sourcePath, isDirectory: &isDirObj) && isDirObj.boolValue
                if !isDir {
                    finalDest = await resolveDuplicateRemotePath(serial: serial, desiredPath: item.destinationPath)
                    updateItem(id: itemID) { $0.destinationPath = finalDest }
                }

                try await adb.push(serial: serial, localPath: item.sourcePath, remotePath: finalDest, timeoutSeconds: 600)
                try Task.checkCancellation()

                var verified: Bool?
                if !isDir {
                    updateItem(id: itemID) { $0.status = .verifying }
                    verified = await verifyRemoteSHA256(serial: serial, localURL: URL(fileURLWithPath: item.sourcePath), remotePath: finalDest)
                    onScanAndroidFile?(finalDest)
                }

                let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - start)
                updateItem(id: itemID) {
                    $0.transferredBytes = $0.totalBytes
                    $0.bytesPerSecond = Double($0.totalBytes) / elapsed
                    $0.sha256Verified = verified
                    $0.status = .completed
                }

            case .androidToMac:
                try await adb.pull(serial: serial, remotePath: item.sourcePath, localPath: item.destinationPath, timeoutSeconds: 600)
                try Task.checkCancellation()

                let localURL = URL(fileURLWithPath: item.destinationPath)
                let size = Self.computeLocalSize(url: localURL)
                var verified: Bool?
                var isDirObj: ObjCBool = false
                if FileManager.default.fileExists(atPath: localURL.path, isDirectory: &isDirObj), !isDirObj.boolValue {
                    updateItem(id: itemID) { $0.status = .verifying }
                    verified = await verifyRemoteSHA256(serial: serial, localURL: localURL, remotePath: item.sourcePath)
                }

                let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - start)
                updateItem(id: itemID) {
                    $0.transferredBytes = size
                    $0.bytesPerSecond = Double(size) / elapsed
                    $0.sha256Verified = verified
                    $0.status = .completed
                }
            }
        } catch is CancellationError {
            updateItem(id: itemID) { $0.status = .cancelled }
        } catch let err as MirroringError {
            updateItem(id: itemID) { $0.status = .failed(err.title) }
            await diagnostics.log(.error, category: "FileTransfer", "Transfer failed: \(err.title)")
        } catch {
            updateItem(id: itemID) { $0.status = .failed(error.localizedDescription) }
        }
        activeTasks[itemID] = nil
    }

    private func resolveDuplicateRemotePath(serial: String, desiredPath: String) async -> String {
        let existsCheck = try? await adb.shell(serial: serial, arguments: ["test", "-e", desiredPath], timeoutSeconds: 4)
        guard existsCheck?.exitCode == 0 else { return desiredPath }

        let url = URL(fileURLWithPath: desiredPath)
        let dir = url.deletingLastPathComponent().path
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for idx in 2...20 {
            let candidateName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let candidate = "\(dir)/\(candidateName)"
            let check = try? await adb.shell(serial: serial, arguments: ["test", "-e", candidate], timeoutSeconds: 4)
            if check?.exitCode != 0 {
                return candidate
            }
        }
        return desiredPath
    }

    private func verifyRemoteSHA256(serial: String, localURL: URL, remotePath: String) async -> Bool? {
        guard let localDigest = Self.localFileSHA256(url: localURL) else { return nil }
        guard let remoteRes = try? await adb.shell(serial: serial, arguments: ["sha256sum", remotePath], timeoutSeconds: 15),
              remoteRes.exitCode == 0 else {
            return nil
        }
        let remoteHex = remoteRes.stdout.split(whereSeparator: \.isWhitespace).first.map { String($0).lowercased() }
        return remoteHex == localDigest.lowercased()
    }

    private func updateItem(id: UUID, mutate: (inout FileTransferItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[index])
    }

    public static func localFileSHA256(url: URL) -> String? {
        guard let stream = InputStream(url: url) else { return nil }
        stream.open()
        defer { stream.close() }
        var hasher = SHA256()
        let bufferSize = 65536
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read > 0 {
                hasher.update(data: Data(bytes: buffer, count: read))
            } else {
                break
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func computeLocalSize(url: URL) -> Int64 {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
           let fileSize = attrs[.size] as? NSNumber,
           (attrs[.type] as? FileAttributeType) != .typeDirectory {
            return fileSize.int64Value
        }
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            var sum: Int64 = 0
            for case let fileURL as URL in enumerator {
                if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey]), let sz = vals.fileSize {
                    sum += Int64(sz)
                }
            }
            return sum
        }
        return 0
    }
}
