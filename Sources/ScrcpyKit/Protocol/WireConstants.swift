import Foundation

/// Exact constants from Genymobile/scrcpy v5.0.1 (`ControlMessage.java`, `DeviceMessage.java`, `Streamer.java`).
public enum ScrcpyWireConstants {
    public static let serverVersion = "5.0.1"
    public static let deviceNameFieldLength = 64
    public static let packetHeaderSize = 12
    public static let messageMaxSize = 1 << 18 // 262,144 bytes
    public static let controlClipboardMaxLength = messageMaxSize - 14 // 262,130
    public static let deviceClipboardMaxLength = messageMaxSize - 5 // 262,139
    public static let injectTextMaxLength = 300

    public static let packetFlagSession: UInt64 = 1 << 63
    public static let packetFlagConfig: UInt64 = 1 << 62
    public static let packetFlagKeyFrame: UInt64 = 1 << 61
    public static let packetPTSMask: UInt64 = packetFlagKeyFrame - 1

    public static let pointerIDMouse: Int64 = -1
    public static let pointerIDGenericFinger: Int64 = -2
    public static let pointerIDVirtualFinger: Int64 = -3
    public static let sequenceInvalid: UInt64 = 0
}

public enum ControlMessageType: UInt8, Sendable {
    case injectKeycode = 0
    case injectText = 1
    case injectTouchEvent = 2
    case injectScrollEvent = 3
    case backOrScreenOn = 4
    case expandNotificationPanel = 5
    case expandSettingsPanel = 6
    case collapsePanels = 7
    case getClipboard = 8
    case setClipboard = 9
    case setDisplayPower = 10
    case rotateDevice = 11
    case uhidCreate = 12
    case uhidInput = 13
    case uhidDestroy = 14
    case openHardKeyboardSettings = 15
    case startApp = 16
    case resetVideo = 17
    case cameraSetTorch = 18
    case cameraZoomIn = 19
    case cameraZoomOut = 20
    case resizeDisplay = 21
    case scanFile = 22
}

public enum DeviceMessageType: UInt8, Sendable {
    case clipboard = 0
    case ackClipboard = 1
    case uhidOutput = 2
}

public enum AndroidKeyEventAction: UInt8, Sendable {
    case down = 0
    case up = 1
    case multiple = 2
}

public enum AndroidMotionEventAction: UInt8, Sendable {
    case down = 0
    case up = 1
    case move = 2
    case cancel = 3
    case pointerDown = 5
    case pointerUp = 6
    case hoverMove = 7
}

public struct AndroidMotionButtons: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let primary = AndroidMotionButtons(rawValue: 1 << 0)
    public static let secondary = AndroidMotionButtons(rawValue: 1 << 1)
    public static let tertiary = AndroidMotionButtons(rawValue: 1 << 2)
    public static let back = AndroidMotionButtons(rawValue: 1 << 3)
    public static let forward = AndroidMotionButtons(rawValue: 1 << 4)
}

public struct AndroidMetaState: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let altOn = AndroidMetaState(rawValue: 0x02)
    public static let altLeftOn = AndroidMetaState(rawValue: 0x10)
    public static let shiftOn = AndroidMetaState(rawValue: 0x01)
    public static let shiftLeftOn = AndroidMetaState(rawValue: 0x40)
    public static let ctrlOn = AndroidMetaState(rawValue: 0x1000)
    public static let ctrlLeftOn = AndroidMetaState(rawValue: 0x2000)
    public static let metaOn = AndroidMetaState(rawValue: 0x10000)
    public static let metaLeftOn = AndroidMetaState(rawValue: 0x20000)
}

public enum AndroidKeyCode: UInt32, Sendable {
    case home = 3
    case back = 4
    case dpadUp = 19
    case dpadDown = 20
    case dpadLeft = 21
    case dpadRight = 22
    case dpadCenter = 23
    case volumeUp = 24
    case volumeDown = 25
    case power = 26
    case tab = 61
    case space = 62
    case enter = 66
    case del = 67
    case escape = 111
    case forwardDel = 112
    case moveHome = 122
    case moveEnd = 123
    case pageUp = 92
    case pageDown = 93
    case appSwitch = 187
    case cut = 277
    case copy = 278
    case paste = 279

    // Letters A-Z (29...54)
    case a = 29, b = 30, c = 31, d = 32, e = 33, f = 34, g = 35, h = 36, i = 37
    case j = 38, k = 39, l = 40, m = 41, n = 42, o = 43, p = 44, q = 45, r = 46
    case s = 47, t = 48, u = 49, v = 50, w = 51, x = 52, y = 53, z = 54

    // Digits 0-9 (7...16)
    case num0 = 7, num1 = 8, num2 = 9, num3 = 10, num4 = 11
    case num5 = 12, num6 = 13, num7 = 14, num8 = 15, num9 = 16
}

public enum CopyKeyMode: UInt8, Sendable {
    case none = 0
    case copy = 1
    case cut = 2
}

public struct ScrcpyPosition: Sendable, Equatable {
    public let x: Int32
    public let y: Int32
    public let screenWidth: UInt16
    public let screenHeight: UInt16

    public init(x: Int32, y: Int32, screenWidth: UInt16, screenHeight: UInt16) {
        self.x = x
        self.y = y
        self.screenWidth = screenWidth
        self.screenHeight = screenHeight
    }
}
