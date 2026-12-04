import AppKit
import MetalKit
import MirroringCore
import SwiftUI

public final class MirroringCanvasNSView: MTKView {
    public var inputManager: RemoteInputManager?
    public var shortcutsProvider: (() -> [ShortcutBinding])?
    public var onDroppedFileURLs: (([URL]) -> Void)?
    public var onHoverTopRegionChanged: ((Bool) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    public override init(frame frameRect: CGRect, device: MTLDevice?) {
        super.init(frame: frameRect, device: device)
        setupGesturesAndDragDrop()
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
        setupGesturesAndDragDrop()
    }

    private func setupGesturesAndDragDrop() {
        registerForDraggedTypes([.fileURL])
        let mag = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnification(_:)))
        addGestureRecognizer(mag)
    }

    public override var acceptsFirstResponder: Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let inTopZone = pt.y >= max(0, bounds.height - 84)
        onHoverTopRegionChanged?(inTopZone)
    }

    public override func mouseExited(with event: NSEvent) {
        onHoverTopRegionChanged?(false)
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        inputManager?.handleMouseDown(viewPoint: pt, viewSize: bounds.size, buttonNumber: event.buttonNumber)
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        inputManager?.handleMouseDown(viewPoint: pt, viewSize: bounds.size, buttonNumber: 1)
    }

    public override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        inputManager?.handleMouseDragged(viewPoint: pt, viewSize: bounds.size, buttonNumber: event.buttonNumber)
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        inputManager?.handleMouseUp(viewPoint: pt, viewSize: bounds.size, buttonNumber: event.buttonNumber)
    }

    public override func rightMouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        inputManager?.handleMouseUp(viewPoint: pt, viewSize: bounds.size, buttonNumber: 1)
    }

    public override func scrollWheel(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        inputManager?.handleScroll(
            viewPoint: pt,
            viewSize: bounds.size,
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas
        )
    }

    @objc private func handleMagnification(_ recognizer: NSMagnificationGestureRecognizer) {
        let pt = recognizer.location(in: self)
        let phase: NSEvent.Phase
        switch recognizer.state {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended: phase = .ended
        case .cancelled, .failed: phase = .cancelled
        default: return
        }
        inputManager?.handleMagnify(phase: phase, magnification: recognizer.magnification, anchorViewPoint: pt, viewSize: bounds.size)
    }

    public override func keyDown(with event: NSEvent) {
        let shortcuts = shortcutsProvider?() ?? ShortcutBinding.defaults
        if inputManager?.handleKeyDown(event: event, shortcuts: shortcuts) == false {
            super.keyDown(with: event)
        }
    }

    public override func keyUp(with event: NSEvent) {
        inputManager?.handleKeyUp(event: event)
    }

    public override func flagsChanged(with event: NSEvent) {
        // Release stuck inputs if focus or modifier transitions happen unexpectedly
        super.flagsChanged(with: event)
    }

    // MARK: - Finder Drag-and-Drop
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractDraggedFileURLs(sender)
        return urls.isEmpty ? [] : .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractDraggedFileURLs(sender)
        guard !urls.isEmpty else { return false }
        onDroppedFileURLs?(urls)
        return true
    }

    private func extractDraggedFileURLs(_ sender: NSDraggingInfo) -> [URL] {
        guard let items = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] else {
            return []
        }
        return items
    }
}

public struct MirroringMetalViewRepresentable: NSViewRepresentable {
    public let renderer: MetalVideoRenderer
    public let inputManager: RemoteInputManager
    public let shortcutsProvider: () -> [ShortcutBinding]
    public let onViewReady: (MirroringCanvasNSView) -> Void
    public let onDroppedFileURLs: ([URL]) -> Void
    public let onHoverTopRegionChanged: (Bool) -> Void

    public func makeNSView(context: Context) -> MirroringCanvasNSView {
        let view = MirroringCanvasNSView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        renderer.configure(mtkView: view)
        view.inputManager = inputManager
        view.shortcutsProvider = shortcutsProvider
        view.onDroppedFileURLs = onDroppedFileURLs
        view.onHoverTopRegionChanged = onHoverTopRegionChanged
        DispatchQueue.main.async {
            onViewReady(view)
        }
        return view
    }

    public func updateNSView(_ nsView: MirroringCanvasNSView, context: Context) {
        nsView.inputManager = inputManager
        nsView.shortcutsProvider = shortcutsProvider
        nsView.onDroppedFileURLs = onDroppedFileURLs
        nsView.onHoverTopRegionChanged = onHoverTopRegionChanged
    }
}
