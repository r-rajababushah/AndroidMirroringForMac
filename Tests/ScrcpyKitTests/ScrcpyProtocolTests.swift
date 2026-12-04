import Foundation
@testable import MirroringCore
@testable import ScrcpyKit
import Testing

@Suite("scrcpy v5.0.1 Wire Protocol Tests")
struct ScrcpyProtocolTests {
    @Test("ControlMessage injectKeycode matches scrcpy test vector")
    func serializeInjectKeycode() {
        let msg = ScrcpyControlMessage.injectKeycode(
            action: .up,
            keycode: AndroidKeyCode.enter.rawValue,
            repeatCount: 5,
            metaState: AndroidMetaState([.shiftOn, .shiftLeftOn]).rawValue
        )
        let bytes = [UInt8](ControlMessageSerializer.serialize(msg))
        let expected: [UInt8] = [
            0x00,
            0x01,
            0x00, 0x00, 0x00, 0x42,
            0x00, 0x00, 0x00, 0x05,
            0x00, 0x00, 0x00, 0x41,
        ]
        #expect(bytes == expected)
    }

    @Test("ControlMessage injectText matches vector and preserves UTF-8 boundaries")
    func serializeInjectText() {
        let bytes = [UInt8](ControlMessageSerializer.serialize(.injectText("hello, world!")))
        let expected: [UInt8] = [
            0x01,
            0x00, 0x00, 0x00, 0x0D,
            0x68, 0x65, 0x6C, 0x6C, 0x6F, 0x2C, 0x20, 0x77, 0x6F, 0x72, 0x6C, 0x64, 0x21,
        ]
        #expect(bytes == expected)

        // Ensure 4-byte emoji near 300-byte boundary is never split mid-codepoint
        let emojis = String(repeating: "😀", count: 80) // 320 UTF-8 bytes
        let truncated = ControlMessageSerializer.truncatedUTF8(emojis, maxBytes: 300)
        #expect(truncated.count == 300)
        #expect(String(data: truncated, encoding: .utf8) != nil)
    }

    @Test("ControlMessage injectTouchEvent matches scrcpy test vector")
    func serializeInjectTouch() {
        let msg = ScrcpyControlMessage.injectTouchEvent(
            action: .down,
            pointerId: 0x1234_5678_8765_4321,
            position: ScrcpyPosition(x: 100, y: 200, screenWidth: 1080, screenHeight: 1920),
            pressure: 1.0,
            actionButton: AndroidMotionButtons.primary.rawValue,
            buttons: AndroidMotionButtons.primary.rawValue
        )
        let bytes = [UInt8](ControlMessageSerializer.serialize(msg))
        let expected: [UInt8] = [
            0x02,
            0x00,
            0x12, 0x34, 0x56, 0x78, 0x87, 0x65, 0x43, 0x21,
            0x00, 0x00, 0x00, 0x64, 0x00, 0x00, 0x00, 0xC8,
            0x04, 0x38, 0x07, 0x80,
            0xFF, 0xFF,
            0x00, 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x01,
        ]
        #expect(bytes == expected)
    }

    @Test("ControlMessage injectScrollEvent matches scrcpy test vector")
    func serializeInjectScroll() {
        let msg = ScrcpyControlMessage.injectScrollEvent(
            position: ScrcpyPosition(x: 260, y: 1026, screenWidth: 1080, screenHeight: 1920),
            hScroll: 16,
            vScroll: -16,
            buttons: 1
        )
        let bytes = [UInt8](ControlMessageSerializer.serialize(msg))
        let expected: [UInt8] = [
            0x03,
            0x00, 0x00, 0x01, 0x04, 0x00, 0x00, 0x04, 0x02,
            0x04, 0x38, 0x07, 0x80,
            0x7F, 0xFF,
            0x80, 0x00,
            0x00, 0x00, 0x00, 0x01,
        ]
        #expect(bytes == expected)
    }

    @Test("ControlMessage display power, clipboard, startApp, resize, scanFile match vectors")
    func serializeRemainingControlMessages() {
        #expect([UInt8](ControlMessageSerializer.serialize(.backOrScreenOn(action: .up))) == [0x04, 0x01])
        #expect([UInt8](ControlMessageSerializer.serialize(.expandNotificationPanel)) == [0x05])
        #expect([UInt8](ControlMessageSerializer.serialize(.expandSettingsPanel)) == [0x06])
        #expect([UInt8](ControlMessageSerializer.serialize(.collapsePanels)) == [0x07])
        #expect([UInt8](ControlMessageSerializer.serialize(.getClipboard(copyKey: .copy))) == [0x08, 0x01])
        #expect([UInt8](ControlMessageSerializer.serialize(.setDisplayPower(on: true))) == [0x0A, 0x01])
        #expect([UInt8](ControlMessageSerializer.serialize(.setDisplayPower(on: false))) == [0x0A, 0x00])
        #expect([UInt8](ControlMessageSerializer.serialize(.rotateDevice)) == [0x0B])
        #expect([UInt8](ControlMessageSerializer.serialize(.startApp("firefox"))) == [
            0x10, 7, 0x66, 0x69, 0x72, 0x65, 0x66, 0x6F, 0x78
        ])
        #expect([UInt8](ControlMessageSerializer.serialize(.resizeDisplay(width: 1920, height: 1080))) == [
            0x15, 0x07, 0x80, 0x04, 0x38
        ])
        #expect([UInt8](ControlMessageSerializer.serialize(.scanFile("/sdcard/Download"))) == [
            0x16, 0x00, 0x00, 0x00, 0x10,
            0x2F, 0x73, 0x64, 0x63, 0x61, 0x72, 0x64, 0x2F,
            0x44, 0x6F, 0x77, 0x6E, 0x6C, 0x6F, 0x61, 0x64,
        ])

        let clip = [UInt8](ControlMessageSerializer.serialize(.setClipboard(sequence: 0x0102030405060708, text: "hello, world!", paste: true)))
        #expect(clip == [
            0x09,
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
            0x01,
            0x00, 0x00, 0x00, 0x0D,
            0x68, 0x65, 0x6C, 0x6C, 0x6F, 0x2C, 0x20, 0x77, 0x6F, 0x72, 0x6C, 0x64, 0x21,
        ])
    }

    @Test("DeviceMessageParser deserializes clipboard, ack, uhid, and rejects invalid lengths")
    func deserializeDeviceMessages() throws {
        let clipData = Data([0x00, 0x00, 0x00, 0x00, 0x03, 0x41, 0x42, 0x43])
        // Partial first
        #expect(try DeviceMessageParser.parse(from: clipData.prefix(4)) == .needMoreBytes)
        let clipResult = try DeviceMessageParser.parse(from: clipData)
        #expect(clipResult == .message(.clipboard("ABC"), bytesConsumed: 8))

        let ackData = Data([0x01, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        #expect(try DeviceMessageParser.parse(from: ackData) == .message(.ackClipboard(sequence: 0x0102030405060708), bytesConsumed: 9))

        let uhidData = Data([0x02, 0x00, 42, 0x00, 0x05, 1, 2, 3, 4, 5])
        #expect(try DeviceMessageParser.parse(from: uhidData) == .message(.uhidOutput(id: 42, data: Data([1, 2, 3, 4, 5])), bytesConsumed: 10))

        // Oversized clipboard DoS guard
        let oversized = Data([0x00, 0x7F, 0xFF, 0xFF, 0xFF])
        #expect(throws: Error.self) {
            _ = try DeviceMessageParser.parse(from: oversized)
        }
    }

    @Test("ScrcpyPacketHeader parses session and media headers")
    func parsePacketHeaders() throws {
        // Session packet: width=1080, height=2400, clientResized=true
        var sessionHdr = Data()
        sessionHdr.appendBigEndian(UInt32(0x8000_0001))
        sessionHdr.appendBigEndian(UInt32(1080))
        sessionHdr.appendBigEndian(UInt32(2400))
        #expect(try ScrcpyPacketHeader.parse(sessionHdr) == .session(width: 1080, height: 2400, clientResized: true))

        // Media keyframe packet
        var mediaHdr = Data()
        let ptsFlags = ScrcpyWireConstants.packetFlagKeyFrame | UInt64(123_456)
        mediaHdr.appendBigEndian(ptsFlags)
        mediaHdr.appendBigEndian(UInt32(4096))
        #expect(try ScrcpyPacketHeader.parse(mediaHdr) == .media(ptsUs: 123_456, isConfig: false, isKeyFrame: true, packetSize: 4096))
    }

    @Test("CoordinateMapper maps portrait and landscape resize accurately")
    func coordinateMapperPortraitAndLandscape() {
        // Portrait 1080x2400 inside wider 800x800 view
        let mappedCenter = CoordinateMapper.mapViewPointToDevice(
            viewPoint: CGPoint(x: 400, y: 400),
            viewSize: CGSize(width: 800, height: 800),
            videoSize: CGSize(width: 1080, height: 2400)
        )
        #expect(mappedCenter?.x == 540)
        #expect(mappedCenter?.y == 1200)

        // Top-left in top-left Android coords corresponds to top of fitted rect in AppKit bottom-left view
        let fit = CoordinateMapper.aspectFitRect(viewSize: CGSize(width: 800, height: 800), videoSize: CGSize(width: 1080, height: 2400))
        let topLeft = CoordinateMapper.mapViewPointToDevice(
            viewPoint: CGPoint(x: fit.minX, y: fit.maxY),
            viewSize: CGSize(width: 800, height: 800),
            videoSize: CGSize(width: 1080, height: 2400)
        )
        #expect(topLeft?.x == 0)
        #expect(topLeft?.y == 0)
    }
}
