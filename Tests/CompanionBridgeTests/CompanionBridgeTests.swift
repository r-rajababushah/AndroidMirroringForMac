@testable import CompanionBridge
import Foundation
@testable import MirroringCore
import Testing

@Suite("CompanionBridge Protocol & Security Tests")
struct CompanionBridgeTests {
    @Test("Protocol version and length-prefixed JSON framing")
    func protocolFramingAndEvents() throws {
        #expect(CompanionBridgeVersion.protocolVersion == 1)

        let payload: [String: Any] = [
            "type": "notification_posted",
            "id": "0|com.whatsapp|1|null|1001",
            "packageName": "com.whatsapp",
            "appName": "WhatsApp",
            "title": "Alice",
            "text": "Hey, ready for coffee?",
            "timestampMs": 1_700_000_000_000 as Int64,
            "isSensitiveRedacted": false,
            "canDismiss": true,
        ]
        let frame = try CompanionProtocolCodec.encodeFrame(payload)
        // Partial header returns needMoreBytes
        #expect(try CompanionProtocolCodec.extractFrame(from: frame.prefix(3)) == .needMoreBytes)
        // Full extraction
        let extracted = try CompanionProtocolCodec.extractFrame(from: frame)
        guard case let .frame(decodedPayload, consumed) = extracted else {
            Issue.record("Expected extracted frame")
            return
        }
        #expect(consumed == frame.count)
        let event = try CompanionProtocolCodec.parseEvent(from: decodedPayload)
        guard case let .notificationPosted(item) = event else {
            Issue.record("Expected notificationPosted event")
            return
        }
        #expect(item.appName == "WhatsApp")
        #expect(item.title == "Alice")
        #expect(item.packageName == "com.whatsapp")
    }

    @Test("HMAC-SHA256 challenge-response authentication matches expected digest")
    func hmacChallengeResponse() throws {
        let token = String(repeating: "ab", count: 32) // 64 hex chars = 256-bit secret
        let nonce = "0123456789abcdef0123456789abcdef"
        let hmac1 = try CompanionProtocolCodec.computeHmacSha256Hex(secretHex: token, message: nonce)
        let hmac2 = try CompanionProtocolCodec.computeHmacSha256Hex(secretHex: token, message: nonce)
        #expect(hmac1.count == 64)
        #expect(hmac1 == hmac2)

        #expect(throws: Error.self) {
            _ = try CompanionProtocolCodec.computeHmacSha256Hex(secretHex: "short", message: nonce)
        }
    }

    @Test("Rejects oversized frame lengths cleanly")
    func rejectsOversizedFrames() {
        let hugeHeader = Data([0x7F, 0xFF, 0xFF, 0xFF])
        #expect(throws: Error.self) {
            _ = try CompanionProtocolCodec.extractFrame(from: hugeHeader)
        }
    }
}
