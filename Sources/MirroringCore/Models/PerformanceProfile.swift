import Foundation

public enum VideoCodecType: String, Codable, CaseIterable, Sendable {
    case h264 = "h264"
    case h265 = "h265"

    public var displayName: String {
        switch self {
        case .h264: return "H.264 (Intel Compatible Default)"
        case .h265: return "H.265 / HEVC (High Efficiency)"
        }
    }

    public var fourCC: UInt32 {
        switch self {
        case .h264: return 0x68323634 // "h264"
        case .h265: return 0x68323635 // "h265"
        }
    }
}

public enum AudioCodecType: String, Codable, CaseIterable, Sendable {
    case aac = "aac"
    case raw = "raw"
    case flac = "flac"
    case opus = "opus"

    public var displayName: String {
        switch self {
        case .aac: return "AAC (Low Bandwidth Wi-Fi)"
        case .raw: return "Raw PCM 48kHz (Ultra-Low Latency)"
        case .flac: return "FLAC (Lossless Compressed)"
        case .opus: return "Opus (Subprocess / Legacy)"
        }
    }

    public var fourCC: UInt32 {
        switch self {
        case .opus: return 0x6F707573 // "opus"
        case .aac:  return 0x00616163 // "\0aac"
        case .flac: return 0x666C6163 // "flac"
        case .raw:  return 0x00726177 // "\0raw"
        }
    }
}

public enum PerformanceProfile: String, Codable, CaseIterable, Sendable {
    case batterySaver = "battery_saver"
    case balanced = "balanced"
    case highQuality = "high_quality"
    case maximumQuality = "maximum_quality"
    case custom = "custom"

    public var title: String {
        switch self {
        case .batterySaver: return "Battery Saver"
        case .balanced: return "Balanced"
        case .highQuality: return "High Quality"
        case .maximumQuality: return "Maximum Quality"
        case .custom: return "Custom"
        }
    }

    public var summary: String {
        switch self {
        case .batterySaver: return "~720p · 30 FPS · 3 Mbps"
        case .balanced: return "~1280p · 30 FPS · 5 Mbps (Intel Recommended)"
        case .highQuality: return "~1920p · 60 FPS · 10 Mbps"
        case .maximumQuality: return "Native · 60 FPS · 16+ Mbps"
        case .custom: return "User-defined video parameters"
        }
    }

    /// Engineering targets per Section 10.
    public var maxDimension: Int {
        switch self {
        case .batterySaver: return 720
        case .balanced: return 1280
        case .highQuality: return 1920
        case .maximumQuality: return 0 // native device resolution
        case .custom: return 1280
        }
    }

    public var maxFPS: Int {
        switch self {
        case .batterySaver: return 30
        case .balanced: return 30
        case .highQuality: return 60
        case .maximumQuality: return 60
        case .custom: return 30
        }
    }

    public var bitrateBps: Int {
        switch self {
        case .batterySaver: return 3_000_000
        case .balanced: return 5_000_000
        case .highQuality: return 10_000_000
        case .maximumQuality: return 16_000_000
        case .custom: return 5_000_000
        }
    }

    /// Automatically selects a conservative profile on Intel Macs.
    public static func recommendedDefault(isIntel: Bool) -> PerformanceProfile {
        isIntel ? .balanced : .highQuality
    }
}

public enum DisplayDisconnectBehavior: String, Codable, CaseIterable, Sendable {
    case restorePrevious = "restore"
    case keepScreenOff = "power_off"
    case wakeScreenOn = "wake_on"

    public var title: String {
        switch self {
        case .restorePrevious: return "Restore Phone Screen Safely"
        case .keepScreenOff: return "Power Off (Lock) Phone Screen"
        case .wakeScreenOn: return "Leave Physical Screen On"
        }
    }
}

public enum ConnectionQuality: String, Codable, Sendable {
    case excellent = "Excellent"
    case good = "Good"
    case fair = "Fair"
    case poor = "Poor"
    case wired = "USB Wired"
    case unknown = "Measuring…"
}
