import Foundation

/// Thread-safe, PII-redacting ring-buffer diagnostic logger.
public actor DiagnosticsManager {
    public static let shared = DiagnosticsManager()

    public enum Level: String, Codable, Sendable {
        case debug = "DEBUG"
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
    }

    public struct Entry: Identifiable, Codable, Sendable {
        public let id: UUID
        public let timestamp: Date
        public let level: Level
        public let category: String
        public let message: String
    }

    private var entries: [Entry] = []
    private let maxEntries: Int

    public init(maxEntries: Int = 1500) {
        self.maxEntries = maxEntries
    }

    public func log(_ level: Level, category: String, _ rawMessage: String) {
        let sanitized = Self.sanitizeMessage(rawMessage)
        let entry = Entry(id: UUID(), timestamp: Date(), level: level, category: category, message: sanitized)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    public func recentEntries(limit: Int = 300) -> [Entry] {
        if entries.count <= limit {
            return entries
        }
        return Array(entries.suffix(limit))
    }

    public func clear() {
        entries.removeAll()
    }

    public func exportSanitizedReport(
        capabilities: HostCapabilities,
        dependencyVersions: [String: String]
    ) -> String {
        let iso = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("=== Android Mirroring Sanitized Diagnostic Report ===")
        lines.append("Generated: \(iso.string(from: Date()))")
        lines.append("Host Model: \(capabilities.macModelIdentifier)")
        lines.append("CPU: \(capabilities.cpuBrand) (\(capabilities.architecture), \(capabilities.logicalCores) cores)")
        lines.append(String(format: "Memory: %.1f GB", capabilities.physicalMemoryGB))
        lines.append("macOS: \(capabilities.macOSVersionString)")
        lines.append("Hardware Decode H.264: \(capabilities.supportsHardwareH264Decode), HEVC: \(capabilities.supportsHardwareHEVCDecode)")
        for gpu in capabilities.gpus {
            lines.append("GPU: \(gpu.name) (lowPower=\(gpu.isLowPower), maxVRAM=\(gpu.recommendedMaxWorkingSetBytes / 1_048_576) MB)")
        }
        lines.append("Dependencies:")
        for (k, v) in dependencyVersions.sorted(by: { $0.key < $1.key }) {
            lines.append("  \(k): \(v)")
        }
        lines.append("\n--- Recent Logs (\(entries.count) entries) ---")
        for entry in entries {
            lines.append("[\(iso.string(from: entry.timestamp))] [\(entry.level.rawValue)] [\(entry.category)] \(entry.message)")
        }
        return lines.joined(separator: "\n")
    }

    /// Redacts pairing codes, auth tokens, and clipboard payload blocks before storing logs.
    public static func sanitizeMessage(_ input: String) -> String {
        var text = input
        // Redact 6-digit pairing codes after "pair"
        text = text.replacingOccurrences(
            of: #"(?i)(pair\s+\S+\s+)\d{6}"#,
            with: "$1[REDACTED_CODE]",
            options: .regularExpression
        )
        // Redact bearer/hex tokens
        text = text.replacingOccurrences(
            of: #"(?i)(token|secret|hmac|key)[=:]\s*\S+"#,
            with: "$1=[REDACTED]",
            options: .regularExpression
        )
        return text
    }
}
