import Foundation
import MirroringCore

public struct ADBBatteryInfo: Sendable, Equatable {
    public let level: Int?
    public let isCharging: Bool
    public let statusText: String
}

public struct ADBPowerAndLockState: Sendable, Equatable {
    public let isScreenOn: Bool?
    public let isKeyguardLocked: Bool?
    public let isInteractive: Bool?
    public let displayPowerMode: String?

    public func inferredPhysicalState(isMirroringWithScreenOff: Bool) -> PhysicalDisplayState {
        if isKeyguardLocked == true {
            return .secureLockScreen
        }
        if isMirroringWithScreenOff {
            return .physicalScreenOffMirroring
        }
        if let on = isScreenOn {
            return on ? .physicalScreenOn : .deviceSleeping
        }
        return .unknown
    }
}

/// Pure, unit-testable parsers for ADB CLI and Android `dumpsys` outputs.
public enum ADBOutputParsers {
    /// Parses `adb devices -l` output into `AndroidDevice` entries.
    public static func parseDevicesList(_ output: String) -> [AndroidDevice] {
        var devices: [AndroidDevice] = []
        let lines = output.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") {
                continue
            }

            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }

            let serial = tokens[0]
            let rawState = tokens[1]
            let state = ADBDeviceState(rawValue: rawState) ?? .unknown

            var model = ""
            var product = ""
            var deviceProp = ""
            for token in tokens.dropFirst(2) {
                if let eq = token.firstIndex(of: ":") {
                    let key = String(token[..<eq])
                    let val = String(token[token.index(after: eq)...]).replacingOccurrences(of: "_", with: " ")
                    switch key {
                    case "model": model = val
                    case "product": product = val
                    case "device": deviceProp = val
                    default: break
                    }
                }
            }

            let isWifi = serial.contains(":") || serial.contains("_adb-tls-connect")
            let transport: DeviceTransport = isWifi ? .wifi : .usb

            var ipAddress: String?
            var port: Int?
            if isWifi, let colonIdx = serial.lastIndex(of: ":") {
                let hostPart = String(serial[..<colonIdx])
                let portPart = String(serial[serial.index(after: colonIdx)...])
                if let parsedPort = Int(portPart) {
                    ipAddress = hostPart
                    port = parsedPort
                }
            }

            let displayModel = !model.isEmpty ? model : (!deviceProp.isEmpty ? deviceProp : product)
            devices.append(AndroidDevice(
                id: serial,
                serial: serial,
                model: displayModel.isEmpty ? serial : displayModel,
                transport: transport,
                adbState: state,
                ipAddress: ipAddress,
                connectionPort: port,
                mdnsServiceName: serial.contains("_adb-tls-connect") ? serial : nil,
                isPaired: state.isAuthorizedAndOnline
            ))
        }
        return devices
    }

    /// Parses `adb mdns services` output into `DiscoveredMDNSService` models.
    /// Expected format examples:
    /// `adb-ABC123-xyz	_adb-tls-connect._tcp	192.168.1.42:37891`
    /// `adb-ABC123-xyz	_adb-tls-pairing._tcp.	192.168.1.42:41235`
    public static func parseMDNSServices(_ output: String) -> [DiscoveredMDNSService] {
        var services: [DiscoveredMDNSService] = []
        let lines = output.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of") || line.hasPrefix("*") {
                continue
            }
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 3 else { continue }

            let name = tokens[0]
            let rawType = tokens[1].trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let endpoint = tokens[2]

            let kind: DiscoveredMDNSService.Kind
            if rawType.contains("_adb-tls-connect") {
                kind = .tlsConnect
            } else if rawType.contains("_adb-tls-pairing") {
                kind = .tlsPairing
            } else if rawType.contains("_adb._tcp") {
                kind = .tcpLegacy
            } else {
                continue
            }

            guard let colon = endpoint.lastIndex(of: ":"),
                  let port = Int(endpoint[endpoint.index(after: colon)...]) else {
                continue
            }
            let host = String(endpoint[..<colon])
            services.append(DiscoveredMDNSService(
                serviceName: name,
                kind: kind,
                host: host,
                port: port
            ))
        }
        return services
    }

    /// Parses `adb shell dumpsys battery` output.
    public static func parseBatteryDump(_ output: String) -> ADBBatteryInfo {
        var level: Int?
        var scale: Int = 100
        var ac = false
        var usb = false
        var wireless = false
        var status = 0

        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let value = extractIntValue(prefix: "level:", from: trimmed) {
                level = value
            } else if let s = extractIntValue(prefix: "scale:", from: trimmed), s > 0 {
                scale = s
            } else if trimmed.hasPrefix("AC powered:") {
                ac = trimmed.lowercased().contains("true")
            } else if trimmed.hasPrefix("USB powered:") {
                usb = trimmed.lowercased().contains("true")
            } else if trimmed.hasPrefix("Wireless powered:") {
                wireless = trimmed.lowercased().contains("true")
            } else if let st = extractIntValue(prefix: "status:", from: trimmed) {
                status = st
            }
        }

        let normalizedLevel = level.map { max(0, min(100, ($0 * 100) / max(1, scale))) }
        let isCharging = ac || usb || wireless || status == 2 || status == 5
        let statusText: String
        if status == 5 {
            statusText = "Full"
        } else if isCharging {
            statusText = wireless ? "Charging (Wireless)" : (usb ? "Charging (USB)" : "Charging (AC)")
        } else {
            statusText = "On Battery"
        }

        return ADBBatteryInfo(level: normalizedLevel, isCharging: isCharging, statusText: statusText)
    }

    /// Parses combined `dumpsys power` + `dumpsys window policy` / `dumpsys trust` output.
    public static func parsePowerAndKeyguardDump(_ output: String) -> ADBPowerAndLockState {
        var isScreenOn: Bool?
        var isInteractive: Bool?
        var isKeyguardLocked: Bool?
        var displayPowerMode: String?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.contains("mWakefulness=") {
                if line.contains("Awake") {
                    isScreenOn = true
                } else if line.contains("Asleep") || line.contains("Dozing") {
                    isScreenOn = false
                }
            }
            if line.contains("mInteractive=") {
                isInteractive = line.contains("mInteractive=true")
            }
            if line.contains("mScreenState=") {
                if line.contains("OFF") {
                    displayPowerMode = "OFF"
                } else if line.contains("ON") {
                    displayPowerMode = "ON"
                }
            }
            if line.contains("isStatusBarKeyguard=") {
                isKeyguardLocked = line.contains("isStatusBarKeyguard=true")
            } else if line.contains("mShowingLockscreen=") {
                isKeyguardLocked = line.contains("mShowingLockscreen=true")
            } else if line.contains("mInputRestricted=") && isKeyguardLocked == nil {
                isKeyguardLocked = line.contains("mInputRestricted=true")
            } else if line.contains("mDeviceLocked=") && isKeyguardLocked == nil {
                isKeyguardLocked = line.contains("mDeviceLocked=true")
            }
        }

        return ADBPowerAndLockState(
            isScreenOn: isScreenOn,
            isKeyguardLocked: isKeyguardLocked,
            isInteractive: isInteractive,
            displayPowerMode: displayPowerMode
        )
    }

    /// Parses key=value or single line `getprop` results safely.
    public static func parsePropsDictionary(_ output: String) -> [String: String] {
        var map: [String: String] = [:]
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq])
            let val = String(trimmed[trimmed.index(after: eq)...])
            map[key] = val
        }
        return map
    }

    private static func extractIntValue(prefix: String, from line: String) -> Int? {
        guard line.hasPrefix(prefix) else { return nil }
        let rest = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return Int(rest)
    }
}
