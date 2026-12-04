import Foundation

/// Launchable Android application descriptor retrieved via scrcpy-server or Companion.
public struct AndroidAppEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: String { packageName }
    public let packageName: String
    public let appName: String
    public let isSystem: Bool
    public var iconPNGData: Data?
    public var isFavorite: Bool
    public var lastLaunchedAt: Date?

    public init(
        packageName: String,
        appName: String,
        isSystem: Bool = false,
        iconPNGData: Data? = nil,
        isFavorite: Bool = false,
        lastLaunchedAt: Date? = nil
    ) {
        self.packageName = packageName
        self.appName = appName
        self.isSystem = isSystem
        self.iconPNGData = iconPNGData
        self.isFavorite = isFavorite
        self.lastLaunchedAt = lastLaunchedAt
    }
}

/// Live measured session telemetry (never fabricated; nil/0 until directly observed).
public struct SessionStats: Sendable, Equatable {
    public var resolutionWidth: Int
    public var resolutionHeight: Int
    public var measuredFPS: Double
    public var estimatedBitrateMbps: Double
    public var videoCodec: VideoCodecType
    public var audioCodec: AudioCodecType?
    public var audioEnabled: Bool
    public var audioUnavailableReason: String?
    public var hardwareDecoderActive: Bool
    public var decoderName: String
    public var droppedFrames: Int
    public var decodedFrames: UInt64
    public var lastFrameLatencyMs: Double?
    public var physicalDisplayState: PhysicalDisplayState
    public var batteryPercent: Int?
    public var isCharging: Bool?
    public var connectionQuality: ConnectionQuality
    public var roundTripLatencyMs: Double?
    public var sessionStartedAt: Date?

    public init(
        resolutionWidth: Int = 0,
        resolutionHeight: Int = 0,
        measuredFPS: Double = 0,
        estimatedBitrateMbps: Double = 0,
        videoCodec: VideoCodecType = .h264,
        audioCodec: AudioCodecType? = nil,
        audioEnabled: Bool = false,
        audioUnavailableReason: String? = nil,
        hardwareDecoderActive: Bool = false,
        decoderName: String = "Idle",
        droppedFrames: Int = 0,
        decodedFrames: UInt64 = 0,
        lastFrameLatencyMs: Double? = nil,
        physicalDisplayState: PhysicalDisplayState = .unknown,
        batteryPercent: Int? = nil,
        isCharging: Bool? = nil,
        connectionQuality: ConnectionQuality = .unknown,
        roundTripLatencyMs: Double? = nil,
        sessionStartedAt: Date? = nil
    ) {
        self.resolutionWidth = resolutionWidth
        self.resolutionHeight = resolutionHeight
        self.measuredFPS = measuredFPS
        self.estimatedBitrateMbps = estimatedBitrateMbps
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.audioEnabled = audioEnabled
        self.audioUnavailableReason = audioUnavailableReason
        self.hardwareDecoderActive = hardwareDecoderActive
        self.decoderName = decoderName
        self.droppedFrames = droppedFrames
        self.decodedFrames = decodedFrames
        self.lastFrameLatencyMs = lastFrameLatencyMs
        self.physicalDisplayState = physicalDisplayState
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.connectionQuality = connectionQuality
        self.roundTripLatencyMs = roundTripLatencyMs
        self.sessionStartedAt = sessionStartedAt
    }

    public var resolutionString: String {
        guard resolutionWidth > 0 && resolutionHeight > 0 else { return "—" }
        return "\(resolutionWidth) × \(resolutionHeight)"
    }
}

/// File transfer item state for Mac <-> Android transfers.
public struct FileTransferItem: Identifiable, Sendable, Equatable {
    public enum Direction: String, Sendable {
        case macToAndroid = "Mac → Android"
        case androidToMac = "Android → Mac"
    }

    public enum Status: Equatable, Sendable {
        case queued
        case transferring
        case verifying
        case completed
        case cancelled
        case failed(String)

        public var isTerminal: Bool {
            switch self {
            case .completed, .cancelled, .failed: return true
            case .queued, .transferring, .verifying: return false
            }
        }
    }

    public let id: UUID
    public let direction: Direction
    public let sourcePath: String
    public var destinationPath: String
    public let fileName: String
    public let totalBytes: Int64
    public var transferredBytes: Int64
    public var bytesPerSecond: Double
    public var sha256Verified: Bool?
    public var status: Status

    public init(
        id: UUID = UUID(),
        direction: Direction,
        sourcePath: String,
        destinationPath: String,
        fileName: String,
        totalBytes: Int64,
        transferredBytes: Int64 = 0,
        bytesPerSecond: Double = 0,
        sha256Verified: Bool? = nil,
        status: Status = .queued
    ) {
        self.id = id
        self.direction = direction
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.fileName = fileName
        self.totalBytes = totalBytes
        self.transferredBytes = transferredBytes
        self.bytesPerSecond = bytesPerSecond
        self.sha256Verified = sha256Verified
        self.status = status
    }

    public var progress: Double {
        guard totalBytes > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(transferredBytes) / Double(totalBytes)))
    }
}

/// Forwarded Android notification model delivered by AndroidCompanion.
public struct AndroidNotificationItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String // Android StatusBarNotification key
    public let packageName: String
    public let appName: String
    public let title: String
    public let text: String
    public let timestampMs: Int64
    public let isSensitiveRedacted: Bool
    public let canDismiss: Bool
    public let iconPNGData: Data?

    public init(
        id: String,
        packageName: String,
        appName: String,
        title: String,
        text: String,
        timestampMs: Int64,
        isSensitiveRedacted: Bool = false,
        canDismiss: Bool = true,
        iconPNGData: Data? = nil
    ) {
        self.id = id
        self.packageName = packageName
        self.appName = appName
        self.title = title
        self.text = text
        self.timestampMs = timestampMs
        self.isSensitiveRedacted = isSensitiveRedacted
        self.canDismiss = canDismiss
        self.iconPNGData = iconPNGData
    }
}
