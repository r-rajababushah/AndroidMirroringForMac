import CryptoKit
import Foundation
import MirroringCore

public enum CompanionBridgeVersion {
    public static let protocolVersion = 1
    public static let maxFrameBytes = 1024 * 1024
    public static let abstractSocketName = "android_mirroring_companion"
}

public enum CompanionIncomingEvent: Sendable, Equatable {
    case hello(version: Int, nonce: String)
    case authOK(hmac: String, version: Int)
    case authError(reason: String)
    case pong(requestId: String)
    case telemetry(CompanionTelemetry)
    case appsList(requestId: String, apps: [AndroidAppEntry])
    case notificationPosted(AndroidNotificationItem)
    case notificationRemoved(id: String)
}

public struct CompanionTelemetry: Sendable, Equatable, Codable {
    public let manufacturer: String
    public let model: String
    public let androidVersion: String
    public let sdkInt: Int
    public let batteryPercent: Int
    public let isCharging: Bool
    public let isScreenInteractive: Bool
}

public enum CompanionProtocolCodec {
    public static func encodeFrame(_ jsonObject: [String: Any]) throws -> Data {
        let payload = try JSONSerialization.data(withJSONObject: jsonObject, options: [])
        guard payload.count <= CompanionBridgeVersion.maxFrameBytes else {
            throw MirroringError.protocolMismatch(expected: "<= 1MB frame", actual: "\(payload.count)")
        }
        var frame = Data(capacity: 4 + payload.count)
        var lengthBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &lengthBE) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    public enum FrameDecodeResult: Equatable {
        case needMoreBytes
        case frame(Data, consumed: Int)
    }

    public static func extractFrame(from buffer: Data) throws -> FrameDecodeResult {
        guard buffer.count >= 4 else { return .needMoreBytes }
        let b = [UInt8](buffer.prefix(4))
        let len = Int((UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3]))
        guard len > 0, len <= CompanionBridgeVersion.maxFrameBytes else {
            throw MirroringError.protocolMismatch(expected: "1..1MB companion frame", actual: "\(len)")
        }
        guard buffer.count >= 4 + len else { return .needMoreBytes }
        let payload = buffer.subdata(in: (buffer.startIndex + 4)..<(buffer.startIndex + 4 + len))
        return .frame(payload, consumed: 4 + len)
    }

    public static func parseEvent(from payload: Data) throws -> CompanionIncomingEvent {
        guard let json = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let type = json["type"] as? String else {
            throw MirroringError.protocolMismatch(expected: "JSON object with type", actual: "invalid JSON")
        }

        switch type {
        case "hello":
            let version = json["version"] as? Int ?? 0
            let nonce = json["nonce"] as? String ?? ""
            return .hello(version: version, nonce: nonce)

        case "auth_ok":
            let hmac = json["hmac"] as? String ?? ""
            let version = json["version"] as? Int ?? 1
            return .authOK(hmac: hmac, version: version)

        case "auth_error":
            return .authError(reason: json["reason"] as? String ?? "unauthorized")

        case "pong":
            return .pong(requestId: json["requestId"] as? String ?? "")

        case "telemetry":
            let t = CompanionTelemetry(
                manufacturer: json["manufacturer"] as? String ?? "",
                model: json["model"] as? String ?? "",
                androidVersion: json["androidVersion"] as? String ?? "",
                sdkInt: json["sdkInt"] as? Int ?? 0,
                batteryPercent: json["batteryPercent"] as? Int ?? -1,
                isCharging: json["isCharging"] as? Bool ?? false,
                isScreenInteractive: json["isScreenInteractive"] as? Bool ?? true
            )
            return .telemetry(t)

        case "apps_list":
            let reqId = json["requestId"] as? String ?? ""
            let rawApps = json["apps"] as? [[String: Any]] ?? []
            var entries: [AndroidAppEntry] = []
            for item in rawApps {
                guard let pkg = item["packageName"] as? String, PathValidator.isValidPackageName(pkg) else { continue }
                let name = item["appName"] as? String ?? pkg
                let isSys = item["isSystem"] as? Bool ?? false
                let iconData = (item["iconBase64"] as? String).flatMap { Data(base64Encoded: $0) }
                entries.append(AndroidAppEntry(packageName: pkg, appName: name, isSystem: isSys, iconPNGData: iconData))
            }
            return .appsList(requestId: reqId, apps: entries)

        case "notification_posted":
            let id = json["id"] as? String ?? UUID().uuidString
            let pkg = json["packageName"] as? String ?? ""
            let appName = json["appName"] as? String ?? pkg
            let title = json["title"] as? String ?? appName
            let text = json["text"] as? String ?? ""
            let ts = (json["timestampMs"] as? NSNumber)?.int64Value ?? 0
            let redacted = json["isSensitiveRedacted"] as? Bool ?? false
            let canDismiss = json["canDismiss"] as? Bool ?? true
            let iconData = (json["iconBase64"] as? String).flatMap { Data(base64Encoded: $0) }
            return .notificationPosted(AndroidNotificationItem(
                id: id,
                packageName: pkg,
                appName: appName,
                title: title,
                text: text,
                timestampMs: ts,
                isSensitiveRedacted: redacted,
                canDismiss: canDismiss,
                iconPNGData: iconData
            ))

        case "notification_removed":
            return .notificationRemoved(id: json["id"] as? String ?? "")

        default:
            throw MirroringError.protocolMismatch(expected: "Known companion event", actual: type)
        }
    }

    public static func computeHmacSha256Hex(secretHex: String, message: String) throws -> String {
        guard let keyData = dataFromHex(secretHex), keyData.count == 32 else {
            throw MirroringError.invalidInput(detail: "Companion pairing token must be 64 hex characters (256-bit).")
        }
        let key = SymmetricKey(data: keyData)
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    public static func generateRandomHex(byteCount: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func dataFromHex(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }
}
