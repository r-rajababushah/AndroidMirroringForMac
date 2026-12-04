import Foundation

/// Comprehensive error model covering every failure scenario in Section 22 with actionable guidance.
public enum MirroringError: Error, LocalizedError, Sendable, Equatable {
    case adbNotInstalled
    case scrcpyNotInstalled
    case scrcpyServerMissing(expectedVersion: String)
    case deviceNotFound(serial: String?)
    case unauthorizedDevice(serial: String)
    case incorrectPairingCode
    case wirelessDebuggingDisabled
    case hotspotADBNotEnabled(gatewayIP: String)
    case localNetworkPermissionDenied
    case multipleDevicesConnected(count: Int)
    case incompatibleAndroidVersion(detectedVersion: String, requiredMinimum: String)
    case unsupportedCodec(codec: String)
    case videoDecoderFailure(reason: String)
    case audioForwardingFailure(reason: String)
    case wifiInterrupted
    case connectionTimeout(endpoint: String)
    case macSleepInterrupt
    case androidRestarted
    case androidSecureLockScreen
    case unsupportedScreenOff(reason: String)
    case insufficientPermissions(detail: String)
    case protocolMismatch(expected: String, actual: String)
    case invalidInput(detail: String)
    case processFailed(command: String, exitCode: Int32, stderr: String)
    case cancelled

    public var errorDescription: String? {
        title
    }

    public var title: String {
        switch self {
        case .adbNotInstalled:
            return "Android Debug Bridge (ADB) Not Found"
        case .scrcpyNotInstalled:
            return "scrcpy Engine Binary Not Found"
        case .scrcpyServerMissing(let version):
            return "Pinned scrcpy-server (\(version)) Missing"
        case .deviceNotFound(let serial):
            return serial.map { "Android Device (\($0)) Not Found" } ?? "No Android Device Found"
        case .unauthorizedDevice:
            return "Android Device Requires USB/Wireless Authorization"
        case .incorrectPairingCode:
            return "Wireless Pairing Failed — Incorrect Code or Expired Port"
        case .wirelessDebuggingDisabled:
            return "Wireless Debugging Disabled on Android"
        case .hotspotADBNotEnabled(let gatewayIP):
            return "Hotspot Ready (\(gatewayIP)) — Enable Wireless Mode on Phone"
        case .localNetworkPermissionDenied:
            return "macOS Local Network Permission Blocked ADB"
        case .multipleDevicesConnected(let count):
            return "Multiple Android Devices Connected (\(count))"
        case .incompatibleAndroidVersion(let detected, let minReq):
            return "Android \(detected) Does Not Support Full Wireless Features (Requires \(minReq)+)"
        case .unsupportedCodec(let codec):
            return "Video or Audio Codec '\(codec)' Unsupported"
        case .videoDecoderFailure(let reason):
            return "Video Decoder Error: \(reason)"
        case .audioForwardingFailure(let reason):
            return "Audio Forwarding Unavailable: \(reason)"
        case .wifiInterrupted:
            return "Wi-Fi Connection Interrupted"
        case .connectionTimeout(let endpoint):
            return "Connection Timed Out Reaching \(endpoint)"
        case .macSleepInterrupt:
            return "Session Interrupted by Mac Sleep"
        case .androidRestarted:
            return "Android Device Restarted"
        case .androidSecureLockScreen:
            return "Android Device Is Locked"
        case .unsupportedScreenOff(let reason):
            return "Physical Screen-Off Unavailable: \(reason)"
        case .insufficientPermissions(let detail):
            return "Insufficient Device or System Permissions: \(detail)"
        case .protocolMismatch(let expected, let actual):
            return "scrcpy Protocol Version Mismatch (expected \(expected), got \(actual))"
        case .invalidInput(let detail):
            return "Invalid Input: \(detail)"
        case .processFailed(let command, let code, _):
            return "Command '\(command)' Failed (Exit Code \(code))"
        case .cancelled:
            return "Operation Cancelled"
        }
    }

    public var recoverySuggestion: String {
        switch self {
        case .adbNotInstalled:
            return "Run Scripts/setup_dependencies.sh or verify bundled ADB in Android Mirroring.app/Contents/Resources/adb."
        case .scrcpyNotInstalled:
            return "Reinstall Android Mirroring or run Scripts/setup_dependencies.sh to restore pinned scrcpy v5.0.1."
        case .scrcpyServerMissing(let version):
            return "Ensure scrcpy-server v\(version) is bundled in application Resources."
        case .deviceNotFound:
            return "Verify your Android phone is unlocked, connected to the same Wi-Fi network with Wireless Debugging enabled, or plug it in via USB."
        case .unauthorizedDevice:
            return "Unlock your phone and tap 'Allow' on the 'Allow USB/Wireless debugging?' prompt (optionally check 'Always allow from this computer')."
        case .incorrectPairingCode:
            return "On Android, tap 'Pair device with pairing code' again to generate a fresh 6-digit code and pairing port, then retry immediately."
        case .wirelessDebuggingDisabled:
            return "Open Android Settings → Developer options → Wireless debugging, toggle it On, and wait a moment for discovery—or connect via USB to re-enable wireless ADB."
        case .hotspotADBNotEnabled:
            return "1) Plug in USB → unlock phone → tap 'Allow USB debugging?' → click 'Enable Hotspot Wireless'. OR 2) Turn on Wireless debugging on your phone and enter its port."
        case .localNetworkPermissionDenied:
            return "Click 'Reset ADB' or open System Settings → Privacy & Security → Local Network and enable Android Mirroring."
        case .multipleDevicesConnected:
            return "Select the specific Android phone from the Device Picker before connecting."
        case .incompatibleAndroidVersion:
            return "Android 11+ is required for Wireless Debugging pairing and internal audio forwarding. Connect via USB for basic screen mirroring on Android 5–10."
        case .unsupportedCodec:
            return "Switch Video Codec to H.264 in Settings → Display for maximum Intel hardware and Android device compatibility."
        case .videoDecoderFailure:
            return "Switching to H.264 or enabling Software Decoding Fallback in Settings → Display usually resolves encoder/decoder hiccups."
        case .audioForwardingFailure:
            return "Video mirroring continues without audio. Audio forwarding requires Android 11+ and apps that permit playback capture."
        case .wifiInterrupted:
            return "Check that your Mac and Android phone share the same local Wi-Fi network without AP/client isolation. Reconnection will retry automatically."
        case .connectionTimeout:
            return "Verify the IP address and connection port shown under Wireless Debugging on Android (ports change after Wireless Debugging toggles off/on)."
        case .macSleepInterrupt:
            return "Your Mac woke from sleep; Android Mirroring will attempt to rediscover and reconnect automatically."
        case .androidRestarted:
            return "Unlock your Android device after reboot and re-enable Wireless Debugging in Developer options (Android disables Wireless Debugging across reboots)."
        case .androidSecureLockScreen:
            return "Enter your PIN/password on the mirrored screen or unlock with biometrics on the phone itself. Android Mirroring never bypasses secure lock screens."
        case .unsupportedScreenOff:
            return "Some OEM ROMs restrict SurfaceControl display-power commands. Mirroring continues with the physical screen enabled."
        case .insufficientPermissions(let detail):
            return "Grant the required permission in Android Settings (e.g., Notification Access or USB Debugging Security Settings): \(detail)"
        case .protocolMismatch(let expected, _):
            return "Clear stale /data/local/tmp/scrcpy-server.jar on the device and reconnect using pinned scrcpy v\(expected)."
        case .invalidInput(let detail):
            return detail
        case .processFailed(_, _, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Check diagnostic logs in Settings → Advanced." : trimmed
        case .cancelled:
            return "Start a new connection whenever ready."
        }
    }
}
