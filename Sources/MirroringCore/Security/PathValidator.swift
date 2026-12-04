import Foundation

/// Input, path, and protocol boundary sanitization utilities.
public enum PathValidator {
    private static let allowedAndroidRootPrefixes = [
        "/sdcard/",
        "/storage/emulated/0/",
    ]

    /// Validates and normalizes an Android destination directory so transfers cannot escape sandboxed storage or inject shell metacharacters.
    public static func sanitizeAndroidDestinationDirectory(_ rawPath: String) throws -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MirroringError.invalidInput(detail: "Destination path cannot be empty.")
        }
        guard !trimmed.contains("\0"), !trimmed.contains("\n"), !trimmed.contains("\r") else {
            throw MirroringError.invalidInput(detail: "Destination path contains illegal control characters.")
        }
        let normalized = (trimmed as NSString).standardizingPath
        let components = normalized.split(separator: "/").map(String.init)
        guard !components.contains("..") else {
            throw MirroringError.invalidInput(detail: "Path traversal segments ('..') are not allowed.")
        }
        let withTrailingSlash = normalized.hasSuffix("/") ? normalized : normalized + "/"
        guard allowedAndroidRootPrefixes.contains(where: { withTrailingSlash.hasPrefix($0) }) else {
            throw MirroringError.invalidInput(
                detail: "Android destination must reside under /sdcard/ or /storage/emulated/0/."
            )
        }
        return normalized
    }

    /// Sanitizes an individual filename received from an external source or remote device.
    public static func sanitizeFilename(_ rawName: String) throws -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else {
            throw MirroringError.invalidInput(detail: "Invalid filename.")
        }
        guard !trimmed.contains("\0"), !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains("..") else {
            throw MirroringError.invalidInput(detail: "Filename contains forbidden path traversal or separator characters.")
        }
        return trimmed
    }

    /// Builds a safe macOS destination URL ensuring canonical resolution stays inside `destinationDirectory`.
    public static func safeLocalDestinationURL(
        forRemoteFilename remoteName: String,
        inDirectory destinationDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let cleanName = try sanitizeFilename(remoteName)
        let dirResolved = destinationDirectory.standardizedFileURL.resolvingSymlinksInPath()
        var candidate = dirResolved.appendingPathComponent(cleanName, isDirectory: false)

        // Duplicate filename handling: file.ext -> file (2).ext
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            candidate = dirResolved.appendingPathComponent(nextName, isDirectory: false)
            counter += 1
        }

        let resolvedCandidate = candidate.standardizedFileURL
        guard resolvedCandidate.path.hasPrefix(dirResolved.path + "/") else {
            throw MirroringError.invalidInput(detail: "Resolved local path escaped target directory.")
        }
        return resolvedCandidate
    }

    /// Validates an Android application package name (`com.example.app`) strictly.
    public static func isValidPackageName(_ packageName: String) -> Bool {
        guard !packageName.isEmpty, packageName.count <= 255 else { return false }
        let pattern = #"^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$"#
        return packageName.range(of: pattern, options: .regularExpression) != nil
    }

    /// Validates an IPv4 / IPv6 / local hostname and port pair for ADB pairing/connection.
    public static func validateHostAndPort(host: String, port: Int) throws -> (String, Int) {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, cleanHost.count <= 253 else {
            throw MirroringError.invalidInput(detail: "Host address cannot be empty.")
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:[]%")
        guard cleanHost.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw MirroringError.invalidInput(detail: "Host address contains invalid characters.")
        }
        guard (1...65535).contains(port) else {
            throw MirroringError.invalidInput(detail: "Port must be between 1 and 65535.")
        }
        return (cleanHost, port)
    }

    /// Validates a 6-digit wireless debugging pairing code.
    public static func validatePairingCode(_ code: String) throws -> String {
        let digits = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.count == 6, digits.allSatisfy(\.isNumber) else {
            throw MirroringError.invalidInput(detail: "Wireless pairing code must be exactly 6 digits.")
        }
        return digits
    }

    /// Validates an ADB serial identifier to prevent flag injection or control characters.
    public static func validateADBSerial(_ serial: String) throws -> String {
        let trimmed = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else {
            throw MirroringError.invalidInput(detail: "Invalid ADB device serial.")
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw MirroringError.invalidInput(detail: "ADB serial contains disallowed characters.")
        }
        return trimmed
    }
}
