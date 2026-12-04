import AppKit
import Foundation
import MirroringCore
import ScrcpyKit

public enum MacKeyboardMapper {
    /// Maps macOS virtual key codes (`NSEvent.keyCode`) to Android `KeyEvent.KEYCODE_*` constants.
    public static func androidKeyCode(forMacKeyCode code: UInt16) -> UInt32? {
        switch code {
        case 36, 76: return AndroidKeyCode.enter.rawValue // Return / Numpad Enter
        case 48: return AndroidKeyCode.tab.rawValue
        case 49: return AndroidKeyCode.space.rawValue
        case 51: return AndroidKeyCode.del.rawValue // Backspace
        case 117: return AndroidKeyCode.forwardDel.rawValue
        case 53: return AndroidKeyCode.escape.rawValue
        case 123: return AndroidKeyCode.dpadLeft.rawValue
        case 124: return AndroidKeyCode.dpadRight.rawValue
        case 125: return AndroidKeyCode.dpadDown.rawValue
        case 126: return AndroidKeyCode.dpadUp.rawValue
        case 115: return AndroidKeyCode.moveHome.rawValue
        case 119: return AndroidKeyCode.moveEnd.rawValue
        case 116: return AndroidKeyCode.pageUp.rawValue
        case 121: return AndroidKeyCode.pageDown.rawValue
        // Letters
        case 0: return AndroidKeyCode.a.rawValue
        case 11: return AndroidKeyCode.b.rawValue
        case 8: return AndroidKeyCode.c.rawValue
        case 2: return AndroidKeyCode.d.rawValue
        case 14: return AndroidKeyCode.e.rawValue
        case 3: return AndroidKeyCode.f.rawValue
        case 5: return AndroidKeyCode.g.rawValue
        case 4: return AndroidKeyCode.h.rawValue
        case 34: return AndroidKeyCode.i.rawValue
        case 38: return AndroidKeyCode.j.rawValue
        case 40: return AndroidKeyCode.k.rawValue
        case 37: return AndroidKeyCode.l.rawValue
        case 46: return AndroidKeyCode.m.rawValue
        case 45: return AndroidKeyCode.n.rawValue
        case 31: return AndroidKeyCode.o.rawValue
        case 35: return AndroidKeyCode.p.rawValue
        case 12: return AndroidKeyCode.q.rawValue
        case 15: return AndroidKeyCode.r.rawValue
        case 1: return AndroidKeyCode.s.rawValue
        case 17: return AndroidKeyCode.t.rawValue
        case 32: return AndroidKeyCode.u.rawValue
        case 9: return AndroidKeyCode.v.rawValue
        case 13: return AndroidKeyCode.w.rawValue
        case 7: return AndroidKeyCode.x.rawValue
        case 16: return AndroidKeyCode.y.rawValue
        case 6: return AndroidKeyCode.z.rawValue
        // Digits
        case 29: return AndroidKeyCode.num0.rawValue
        case 18: return AndroidKeyCode.num1.rawValue
        case 19: return AndroidKeyCode.num2.rawValue
        case 20: return AndroidKeyCode.num3.rawValue
        case 21: return AndroidKeyCode.num4.rawValue
        case 23: return AndroidKeyCode.num5.rawValue
        case 22: return AndroidKeyCode.num6.rawValue
        case 26: return AndroidKeyCode.num7.rawValue
        case 28: return AndroidKeyCode.num8.rawValue
        case 25: return AndroidKeyCode.num9.rawValue
        default: return nil
        }
    }

    public static func androidMetaState(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var meta: AndroidMetaState = []
        if flags.contains(.shift) {
            meta.insert([.shiftOn, .shiftLeftOn])
        }
        if flags.contains(.option) {
            meta.insert([.altOn, .altLeftOn])
        }
        if flags.contains(.control) {
            meta.insert([.ctrlOn, .ctrlLeftOn])
        }
        return meta.rawValue
    }
}

/// Manages active pointers, pinch gestures, keyboard modifiers, and stuck-input prevention.
@MainActor
public final class RemoteInputManager {
    private weak var engine: ScrcpyNativeEngine?
    private var videoSize: CGSize = CGSize(width: 1080, height: 2400)
    private var activeMouseButtons: UInt32 = 0
    private var lastPosition: ScrcpyPosition?
    private var isTouchDown = false
    private var isPinching = false
    private var pinchAnchor: CGPoint = .zero
    private var pinchSpan: CGFloat = 120.0
    private var activeDownKeycodes: Set<UInt32> = []

    public var onShortcutAction: ((ShortcutBinding.Action) -> Void)?
    public var scrollSensitivity: Double = 1.0

    public init() {}

    public func attach(engine: ScrcpyNativeEngine?) {
        self.engine = engine
    }

    public func updateVideoSize(_ size: CGSize) {
        self.videoSize = size
    }

    public func handleMouseDown(viewPoint: CGPoint, viewSize: CGSize, buttonNumber: Int) {
        guard let engine, let pos = CoordinateMapper.mapViewPointToDevice(viewPoint: viewPoint, viewSize: viewSize, videoSize: videoSize) else {
            return
        }
        lastPosition = pos
        if buttonNumber == 1 {
            // Right-click triggers Android Back / Screen On seamlessly (or secondary button)
            engine.sendControl(.backOrScreenOn(action: .down))
            return
        }
        let buttonMask = AndroidMotionButtons.primary.rawValue
        activeMouseButtons |= buttonMask
        isTouchDown = true
        engine.sendControl(.injectTouchEvent(
            action: .down,
            pointerId: ScrcpyWireConstants.pointerIDGenericFinger,
            position: pos,
            pressure: 1.0,
            actionButton: buttonMask,
            buttons: activeMouseButtons
        ))
    }

    public func handleMouseDragged(viewPoint: CGPoint, viewSize: CGSize, buttonNumber: Int) {
        guard buttonNumber != 1, isTouchDown, let engine,
              let pos = CoordinateMapper.mapViewPointToDevice(viewPoint: viewPoint, viewSize: viewSize, videoSize: videoSize) else {
            return
        }
        lastPosition = pos
        engine.sendControl(.injectTouchEvent(
            action: .move,
            pointerId: ScrcpyWireConstants.pointerIDGenericFinger,
            position: pos,
            pressure: 1.0,
            actionButton: 0,
            buttons: activeMouseButtons
        ))
    }

    public func handleMouseUp(viewPoint: CGPoint, viewSize: CGSize, buttonNumber: Int) {
        guard let engine else { return }
        if buttonNumber == 1 {
            engine.sendControl(.backOrScreenOn(action: .up))
            return
        }
        guard isTouchDown else { return }
        let pos = CoordinateMapper.mapViewPointToDevice(viewPoint: viewPoint, viewSize: viewSize, videoSize: videoSize) ?? lastPosition
        activeMouseButtons &= ~AndroidMotionButtons.primary.rawValue
        isTouchDown = false
        if let pos {
            engine.sendControl(.injectTouchEvent(
                action: .up,
                pointerId: ScrcpyWireConstants.pointerIDGenericFinger,
                position: pos,
                pressure: 0.0,
                actionButton: AndroidMotionButtons.primary.rawValue,
                buttons: activeMouseButtons
            ))
        }
    }

    public func handleScroll(viewPoint: CGPoint, viewSize: CGSize, deltaX: CGFloat, deltaY: CGFloat, hasPreciseDeltas: Bool) {
        guard let engine,
              let pos = CoordinateMapper.mapViewPointToDevice(viewPoint: viewPoint, viewSize: viewSize, videoSize: videoSize) else {
            return
        }
        let divisor: CGFloat = hasPreciseDeltas ? 24.0 : 1.0
        let h = Float(max(-16.0, min(16.0, (deltaX / divisor) * scrollSensitivity)))
        let v = Float(max(-16.0, min(16.0, (deltaY / divisor) * scrollSensitivity)))
        guard abs(h) > 0.001 || abs(v) > 0.001 else { return }
        engine.sendControl(.injectScrollEvent(position: pos, hScroll: h, vScroll: v, buttons: activeMouseButtons))
    }

    /// Synthesizes two symmetric virtual fingers for native pinch-to-zoom on trackpad magnification gestures.
    public func handleMagnify(phase: NSEvent.Phase, magnification: CGFloat, anchorViewPoint: CGPoint, viewSize: CGSize) {
        guard let engine else { return }
        let halfSpan = max(24.0, min(min(viewSize.width, viewSize.height) * 0.42, pinchSpan * (1.0 + magnification)))
        let p1View = CGPoint(x: anchorViewPoint.x - halfSpan, y: anchorViewPoint.y)
        let p2View = CGPoint(x: anchorViewPoint.x + halfSpan, y: anchorViewPoint.y)
        guard let pos1 = CoordinateMapper.mapViewPointToDevice(viewPoint: p1View, viewSize: viewSize, videoSize: videoSize),
              let pos2 = CoordinateMapper.mapViewPointToDevice(viewPoint: p2View, viewSize: viewSize, videoSize: videoSize) else {
            return
        }

        let id1: Int64 = 0x1001
        let id2: Int64 = 0x1002
        if phase == .began {
            isPinching = true
            pinchAnchor = anchorViewPoint
            pinchSpan = 110.0
            engine.sendControl(.injectTouchEvent(action: .down, pointerId: id1, position: pos1, pressure: 1.0, actionButton: 0, buttons: 0))
            engine.sendControl(.injectTouchEvent(action: .down, pointerId: id2, position: pos2, pressure: 1.0, actionButton: 0, buttons: 0))
        } else if phase == .changed && isPinching {
            pinchSpan = halfSpan
            engine.sendControl(.injectTouchEvent(action: .move, pointerId: id1, position: pos1, pressure: 1.0, actionButton: 0, buttons: 0))
            engine.sendControl(.injectTouchEvent(action: .move, pointerId: id2, position: pos2, pressure: 1.0, actionButton: 0, buttons: 0))
        } else if phase == .ended || phase == .cancelled {
            if isPinching {
                engine.sendControl(.injectTouchEvent(action: .up, pointerId: id1, position: pos1, pressure: 0.0, actionButton: 0, buttons: 0))
                engine.sendControl(.injectTouchEvent(action: .up, pointerId: id2, position: pos2, pressure: 0.0, actionButton: 0, buttons: 0))
                isPinching = false
                pinchSpan = 120.0
            }
        }
    }

    public func handleKeyDown(event: NSEvent, shortcuts: [ShortcutBinding]) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyChar = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Check customized app & system shortcuts first
        if flags.contains(.command) {
            if let match = shortcuts.first(where: {
                $0.key.lowercased() == keyChar &&
                $0.command == flags.contains(.command) &&
                $0.option == flags.contains(.option) &&
                $0.shift == flags.contains(.shift) &&
                $0.control == flags.contains(.control)
            }) {
                onShortcutAction?(match.action)
                return true
            }
            // Let standard macOS system shortcuts (Cmd+H/Q/M/W) pass through to AppKit menu bar
            if ["h", "q", "m", "w", ","].contains(keyChar) && !flags.contains(.option) {
                return false
            }
        }

        guard let engine else { return false }

        // Special navigation/control keycodes (Enter, Backspace, Arrows, Tab, Escape, Delete)
        let controlCodes: Set<UInt16> = [36, 76, 48, 51, 117, 53, 123, 124, 125, 126, 115, 119, 116, 121]
        if controlCodes.contains(event.keyCode) || flags.contains(.control) || flags.contains(.option) {
            if let androidCode = MacKeyboardMapper.androidKeyCode(forMacKeyCode: event.keyCode) {
                let meta = MacKeyboardMapper.androidMetaState(from: flags)
                activeDownKeycodes.insert(androidCode)
                engine.sendControl(.injectKeycode(
                    action: .down,
                    keycode: androidCode,
                    repeatCount: event.isARepeat ? 1 : 0,
                    metaState: meta
                ))
                return true
            }
        }

        // Printable Unicode, multilingual, and emoji characters via TYPE_INJECT_TEXT
        if let chars = event.characters, !chars.isEmpty, !flags.contains(.command), !flags.contains(.control) {
            engine.sendControl(.injectText(chars))
            return true
        }

        if let androidCode = MacKeyboardMapper.androidKeyCode(forMacKeyCode: event.keyCode) {
            let meta = MacKeyboardMapper.androidMetaState(from: flags)
            activeDownKeycodes.insert(androidCode)
            engine.sendControl(.injectKeycode(
                action: .down,
                keycode: androidCode,
                repeatCount: event.isARepeat ? 1 : 0,
                metaState: meta
            ))
            return true
        }
        return false
    }

    public func handleKeyUp(event: NSEvent) {
        guard let engine else { return }
        if let androidCode = MacKeyboardMapper.androidKeyCode(forMacKeyCode: event.keyCode),
           activeDownKeycodes.remove(androidCode) != nil {
            let meta = MacKeyboardMapper.androidMetaState(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
            engine.sendControl(.injectKeycode(action: .up, keycode: androidCode, repeatCount: 0, metaState: meta))
        }
    }

    /// Releases any active touches, pinch fingers, or held keycodes so Android never gets stuck modifiers/touches.
    public func releaseAllStuckInputs() {
        guard let engine else {
            isTouchDown = false
            isPinching = false
            activeMouseButtons = 0
            activeDownKeycodes.removeAll()
            return
        }
        if isTouchDown, let pos = lastPosition {
            engine.sendControl(.injectTouchEvent(
                action: .up,
                pointerId: ScrcpyWireConstants.pointerIDGenericFinger,
                position: pos,
                pressure: 0.0,
                actionButton: AndroidMotionButtons.primary.rawValue,
                buttons: 0
            ))
        }
        if isPinching, let pos = lastPosition {
            engine.sendControl(.injectTouchEvent(action: .up, pointerId: 0x1001, position: pos, pressure: 0.0, actionButton: 0, buttons: 0))
            engine.sendControl(.injectTouchEvent(action: .up, pointerId: 0x1002, position: pos, pressure: 0.0, actionButton: 0, buttons: 0))
        }
        for keycode in activeDownKeycodes {
            engine.sendControl(.injectKeycode(action: .up, keycode: keycode, repeatCount: 0, metaState: 0))
        }
        isTouchDown = false
        isPinching = false
        activeMouseButtons = 0
        activeDownKeycodes.removeAll()
    }
}
