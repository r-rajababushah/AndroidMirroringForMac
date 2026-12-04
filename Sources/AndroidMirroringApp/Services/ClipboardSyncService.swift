import AppKit
import CryptoKit
import Foundation
import MirroringCore
import ScrcpyKit

/// Bidirectional clipboard bridge between macOS `NSPasteboard` and Android `scrcpy-server` control channel.
/// Strictly avoids logging clipboard contents and uses SHA-256 deduplication to prevent infinite feedback loops.
@MainActor
public final class ClipboardSyncService: ObservableObject {
    @Published public private(set) var lastSyncTimestamp: Date?

    private weak var engine: ScrcpyNativeEngine?
    private let settingsManager: SettingsManager
    private var pollTask: Task<Void, Never>?
    private var lastObservedChangeCount: Int
    private var lastSyncedDigest: Data?
    private var sequenceCounter: UInt64 = 1

    public init(settingsManager: SettingsManager = .shared) {
        self.settingsManager = settingsManager
        self.lastObservedChangeCount = NSPasteboard.general.changeCount
    }

    public func start(engine: ScrcpyNativeEngine) {
        self.engine = engine
        self.lastObservedChangeCount = NSPasteboard.general.changeCount
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 650_000_000)
                self.checkMacPasteboardChange()
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        engine = nil
    }

    public func handleAndroidClipboard(_ text: String) {
        guard settingsManager.settings.clipboardSyncEnabled, !text.isEmpty else { return }
        let digest = Data(SHA256.hash(data: Data(text.utf8)))
        if digest == lastSyncedDigest {
            return
        }
        lastSyncedDigest = digest
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        lastObservedChangeCount = NSPasteboard.general.changeCount
        lastSyncTimestamp = Date()
    }

    public func pushCurrentMacClipboardToAndroid(andPaste paste: Bool) {
        guard settingsManager.settings.clipboardSyncEnabled, let engine else { return }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        let digest = Data(SHA256.hash(data: Data(text.utf8)))
        lastSyncedDigest = digest
        sequenceCounter += 1
        engine.sendControl(.setClipboard(sequence: sequenceCounter, text: text, paste: paste))
        lastSyncTimestamp = Date()
    }

    public func requestAndroidClipboard(copyKey: CopyKeyMode = .none) {
        guard settingsManager.settings.clipboardSyncEnabled, let engine else { return }
        engine.sendControl(.getClipboard(copyKey: copyKey))
    }

    private func checkMacPasteboardChange() {
        guard settingsManager.settings.clipboardSyncEnabled, let engine else { return }
        let currentCount = NSPasteboard.general.changeCount
        guard currentCount != lastObservedChangeCount else { return }
        lastObservedChangeCount = currentCount

        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        let digest = Data(SHA256.hash(data: Data(text.utf8)))
        guard digest != lastSyncedDigest else { return }

        lastSyncedDigest = digest
        sequenceCounter += 1
        engine.sendControl(.setClipboard(sequence: sequenceCounter, text: text, paste: false))
        lastSyncTimestamp = Date()
    }
}
