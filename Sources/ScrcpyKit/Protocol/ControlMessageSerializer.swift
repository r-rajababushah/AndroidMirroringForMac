import Foundation

public enum ScrcpyControlMessage: Sendable, Equatable {
    case injectKeycode(action: AndroidKeyEventAction, keycode: UInt32, repeatCount: UInt32, metaState: UInt32)
    case injectText(String)
    case injectTouchEvent(
        action: AndroidMotionEventAction,
        pointerId: Int64,
        position: ScrcpyPosition,
        pressure: Float,
        actionButton: UInt32,
        buttons: UInt32
    )
    case injectScrollEvent(position: ScrcpyPosition, hScroll: Float, vScroll: Float, buttons: UInt32)
    case backOrScreenOn(action: AndroidKeyEventAction)
    case expandNotificationPanel
    case expandSettingsPanel
    case collapsePanels
    case getClipboard(copyKey: CopyKeyMode)
    case setClipboard(sequence: UInt64, text: String, paste: Bool)
    case setDisplayPower(on: Bool)
    case rotateDevice
    case uhidCreate(id: UInt16, vendorId: UInt16, productId: UInt16, name: String, reportDescriptor: Data)
    case uhidInput(id: UInt16, data: Data)
    case uhidDestroy(id: UInt16)
    case openHardKeyboardSettings
    case startApp(String)
    case resetVideo
    case resizeDisplay(width: UInt16, height: UInt16)
    case scanFile(String)
}

/// Exact byte-for-byte serializer matching `scrcpy v5.0.1` (`test_control_msg_serialize.c` & `ControlMessageReader.java`).
public enum ControlMessageSerializer {
    public static func serialize(_ message: ScrcpyControlMessage) -> Data {
        var data = Data()
        switch message {
        case let .injectKeycode(action, keycode, repeatCount, metaState):
            data.append(ControlMessageType.injectKeycode.rawValue)
            data.append(action.rawValue)
            data.appendBigEndian(keycode)
            data.appendBigEndian(repeatCount)
            data.appendBigEndian(metaState)

        case let .injectText(text):
            let utf8 = truncatedUTF8(text, maxBytes: ScrcpyWireConstants.injectTextMaxLength)
            data.append(ControlMessageType.injectText.rawValue)
            data.appendBigEndian(UInt32(utf8.count))
            data.append(utf8)

        case let .injectTouchEvent(action, pointerId, position, pressure, actionButton, buttons):
            data.append(ControlMessageType.injectTouchEvent.rawValue)
            data.append(action.rawValue)
            data.appendBigEndian(UInt64(bitPattern: pointerId))
            appendPosition(position, to: &data)
            data.appendBigEndian(encodeU16FixedPoint(pressure))
            data.appendBigEndian(actionButton)
            data.appendBigEndian(buttons)

        case let .injectScrollEvent(position, hScroll, vScroll, buttons):
            data.append(ControlMessageType.injectScrollEvent.rawValue)
            appendPosition(position, to: &data)
            data.appendBigEndian(UInt16(bitPattern: encodeI16FixedPoint(hScroll / 16.0)))
            data.appendBigEndian(UInt16(bitPattern: encodeI16FixedPoint(vScroll / 16.0)))
            data.appendBigEndian(buttons)

        case let .backOrScreenOn(action):
            data.append(ControlMessageType.backOrScreenOn.rawValue)
            data.append(action.rawValue)

        case .expandNotificationPanel:
            data.append(ControlMessageType.expandNotificationPanel.rawValue)

        case .expandSettingsPanel:
            data.append(ControlMessageType.expandSettingsPanel.rawValue)

        case .collapsePanels:
            data.append(ControlMessageType.collapsePanels.rawValue)

        case let .getClipboard(copyKey):
            data.append(ControlMessageType.getClipboard.rawValue)
            data.append(copyKey.rawValue)

        case let .setClipboard(sequence, text, paste):
            let utf8 = truncatedUTF8(text, maxBytes: ScrcpyWireConstants.controlClipboardMaxLength)
            data.append(ControlMessageType.setClipboard.rawValue)
            data.appendBigEndian(sequence)
            data.append(paste ? 1 : 0)
            data.appendBigEndian(UInt32(utf8.count))
            data.append(utf8)

        case let .setDisplayPower(on):
            data.append(ControlMessageType.setDisplayPower.rawValue)
            data.append(on ? 1 : 0)

        case .rotateDevice:
            data.append(ControlMessageType.rotateDevice.rawValue)

        case let .uhidCreate(id, vendorId, productId, name, reportDescriptor):
            let nameBytes = truncatedUTF8(name, maxBytes: 255)
            data.append(ControlMessageType.uhidCreate.rawValue)
            data.appendBigEndian(id)
            data.appendBigEndian(vendorId)
            data.appendBigEndian(productId)
            data.append(UInt8(nameBytes.count))
            data.append(nameBytes)
            let descLen = min(reportDescriptor.count, Int(UInt16.max))
            data.appendBigEndian(UInt16(descLen))
            data.append(reportDescriptor.prefix(descLen))

        case let .uhidInput(id, payload):
            let len = min(payload.count, Int(UInt16.max))
            data.append(ControlMessageType.uhidInput.rawValue)
            data.appendBigEndian(id)
            data.appendBigEndian(UInt16(len))
            data.append(payload.prefix(len))

        case let .uhidDestroy(id):
            data.append(ControlMessageType.uhidDestroy.rawValue)
            data.appendBigEndian(id)

        case .openHardKeyboardSettings:
            data.append(ControlMessageType.openHardKeyboardSettings.rawValue)

        case let .startApp(name):
            let utf8 = truncatedUTF8(name, maxBytes: 255)
            data.append(ControlMessageType.startApp.rawValue)
            data.append(UInt8(utf8.count))
            data.append(utf8)

        case .resetVideo:
            data.append(ControlMessageType.resetVideo.rawValue)

        case let .resizeDisplay(width, height):
            data.append(ControlMessageType.resizeDisplay.rawValue)
            data.appendBigEndian(width)
            data.appendBigEndian(height)

        case let .scanFile(path):
            let utf8 = truncatedUTF8(path, maxBytes: ScrcpyWireConstants.messageMaxSize - 5)
            data.append(ControlMessageType.scanFile.rawValue)
            data.appendBigEndian(UInt32(utf8.count))
            data.append(utf8)
        }
        return data
    }

    private static func appendPosition(_ pos: ScrcpyPosition, to data: inout Data) {
        data.appendBigEndian(UInt32(bitPattern: pos.x))
        data.appendBigEndian(UInt32(bitPattern: pos.y))
        data.appendBigEndian(pos.screenWidth)
        data.appendBigEndian(pos.screenHeight)
    }

    /// Encodes [0, 1] into u16 fixed point where 1.0 == 0xFFFF (`sc_float_to_u16fp`).
    public static func encodeU16FixedPoint(_ value: Float) -> UInt16 {
        if value <= 0.0 { return 0 }
        if value >= 1.0 { return 0xFFFF }
        let scaled = Int(value * 65536.0)
        return UInt16(clamping: min(scaled, 0xFFFF))
    }

    /// Encodes [-1, 1] into i16 fixed point where 1.0 == 0x7FFF and -1.0 == -0x8000 (`sc_float_to_i16fp`).
    public static func encodeI16FixedPoint(_ value: Float) -> Int16 {
        if value >= 1.0 { return 0x7FFF }
        if value <= -1.0 { return Int16.min }
        let scaled = Int32((value * 32768.0).rounded())
        return Int16(clamping: min(max(scaled, Int32(Int16.min)), Int32(0x7FFF)))
    }

    /// Truncates a string to at most `maxBytes` UTF-8 bytes without splitting multi-byte code points.
    public static func truncatedUTF8(_ text: String, maxBytes: Int) -> Data {
        let full = Data(text.utf8)
        if full.count <= maxBytes {
            return full
        }
        var len = maxBytes
        while len > 0 && (full[len] & 0xC0) == 0x80 {
            len -= 1
        }
        return full.prefix(len)
    }
}

public extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { bytes in
            append(contentsOf: bytes)
        }
    }

    func readBigEndianUInt16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) << 8 | UInt16(self[offset + 1])
    }

    func readBigEndianUInt32(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 24)
            | (UInt32(self[offset + 1]) << 16)
            | (UInt32(self[offset + 2]) << 8)
            | UInt32(self[offset + 3])
    }

    func readBigEndianUInt64(at offset: Int) -> UInt64 {
        let hi = UInt64(readBigEndianUInt32(at: offset))
        let lo = UInt64(readBigEndianUInt32(at: offset + 4))
        return (hi << 32) | lo
    }
}
