import Foundation
import MirroringCore

public enum ConnectionPhase: Equatable, Sendable {
    case idle
    case discovering
    case connecting(deviceName: String)
    case connected(device: AndroidDevice)
    case reconnecting(attempt: Int, maxAttempts: Int, reason: String)
    case suspendedForMacLock
    case failed(MirroringError)

    public var isActiveOrConnecting: Bool {
        switch self {
        case .discovering, .connecting, .connected, .reconnecting, .suspendedForMacLock:
            return true
        case .idle, .failed:
            return false
        }
    }
}

/// Deterministic exponential backoff and quality classification helper for wireless ADB recovery.
public enum ConnectionRecoveryPolicy {
    public static let defaultMaxAttempts = 4

    public static func retryDelayNanoseconds(attempt: Int) -> UInt64 {
        // 1s, 2s, 4s, 8s capped at 10s
        let clamped = max(1, min(attempt, 5))
        let seconds = min(10.0, pow(2.0, Double(clamped - 1)))
        return UInt64(seconds * 1_000_000_000)
    }

    public static func classifyQuality(
        transport: DeviceTransport,
        roundTripMs: Double?,
        droppedFramesRatio: Double = 0.0
    ) -> ConnectionQuality {
        if transport == .usb {
            return .wired
        }
        guard let rtt = roundTripMs else {
            return .unknown
        }
        if rtt < 15.0 && droppedFramesRatio < 0.02 {
            return .excellent
        } else if rtt < 40.0 && droppedFramesRatio < 0.05 {
            return .good
        } else if rtt < 95.0 && droppedFramesRatio < 0.12 {
            return .fair
        } else {
            return .poor
        }
    }
}
