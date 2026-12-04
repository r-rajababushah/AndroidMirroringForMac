import ADBKit
import AppKit
import Combine
import CompanionBridge
import Foundation
import MirroringCore
import ScrcpyKit
import UserNotifications

public enum MirroringRunState: Equatable {
    case idle
    case connecting(String)
    case streamingNative(device: AndroidDevice)
    case streamingSubprocess(device: AndroidDevice)
    case reconnecting(String)
    case suspendedForLock
    case error(MirroringError)

    public var isMirroring: Bool {
        switch self {
        case .streamingNative, .streamingSubprocess: return true
        default: return false
        }
    }
}

@MainActor
public final class SessionManager: ObservableObject {
    @Published public private(set) var runState: MirroringRunState = .idle
    @Published public private(set) var stats = SessionStats()
    @Published public private(set) var videoSize = CGSize(width: 1080, height: 2400)
    @Published public private(set) var isPhysicalScreenOff = false
    @Published public private(set) var isRecording = false
    @Published public private(set) var recordingElapsedSeconds: Int = 0
    @Published public private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    @Published public private(set) var launchableApps: [AndroidAppEntry] = []
    @Published public private(set) var isLoadingApps = false
    @Published public var toastMessage: String?

    @Published public var showOnboardingSheet = false
    @Published public var showAppLauncher = false
    @Published public var showFileTransferSheet = false
    @Published public var showDashboardPopover = false

    public let capabilities: HostCapabilities
    public let settingsManager: SettingsManager
    public let deviceStore: PairedDeviceStore
    public let adb: ADBManager
    public let discovery: DeviceDiscoveryManager
    public let connectionManager: ConnectionManager
    public let metalRenderer: MetalVideoRenderer?
    public let inputManager = RemoteInputManager()
    public let clipboardService: ClipboardSyncService
    public let fileTransferManager: FileTransferManager
    public let notificationBridge: NotificationBridge
    public let diagnostics: DiagnosticsManager

    public weak var canvasView: MirroringCanvasNSView?
    public weak var mainWindow: NSWindow?

    private var nativeEngine: ScrcpyNativeEngine?
    private let subprocessRunner = SubprocessScrcpyRunner()
    private var telemetryTask: Task<Void, Never>?
    private var recordingTimerTask: Task<Void, Never>?
    private var thermalObserver: NSObjectProtocol?
    private var lastConnectedDevice: AndroidDevice?

    public init(
        settingsManager: SettingsManager = .shared,
        deviceStore: PairedDeviceStore = .shared,
        adb: ADBManager = .shared,
        diagnostics: DiagnosticsManager = .shared
    ) {
        self.capabilities = SystemCapabilityProbe.detect()
        self.settingsManager = settingsManager
        self.deviceStore = deviceStore
        self.adb = adb
        self.diagnostics = diagnostics
        self.discovery = DeviceDiscoveryManager(adb: adb, diagnostics: diagnostics)
        self.connectionManager = ConnectionManager(
            discovery: discovery,
            adb: adb,
            deviceStore: deviceStore,
            settingsManager: settingsManager,
            diagnostics: diagnostics
        )
        self.metalRenderer = MetalVideoRenderer()
        self.clipboardService = ClipboardSyncService(settingsManager: settingsManager)
        self.fileTransferManager = FileTransferManager(adb: adb, diagnostics: diagnostics)
        self.notificationBridge = NotificationBridge(settingsManager: settingsManager)

        wireCallbacks()
    }

    private func wireCallbacks() {
        inputManager.scrollSensitivity = settingsManager.settings.scrollSensitivity
        inputManager.onShortcutAction = { [weak self] action in
            Task { @MainActor [weak self] in
                await self?.performShortcutAction(action)
            }
        }

        fileTransferManager.onScanAndroidFile = { [weak self] remotePath in
            Task { @MainActor [weak self] in
                self?.nativeEngine?.sendControl(.scanFile(remotePath))
            }
        }

        connectionManager.onShouldPauseForSleepOrLock = { [weak self] reason in
            await self?.pauseAndStopStream(reason: reason)
        }
        connectionManager.onShouldResumeSessionAfterWake = { [weak self] device in
            await self?.connectAndMirror(device: device)
        }
        connectionManager.onShouldTerminateForLock = { [weak self] in
            await self?.disconnect()
        }

        notificationBridge.onOpenAppFromNotification = { [weak self] packageName in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.runState.isMirroring {
                    self.launchAndroidApp(packageName)
                } else if let dev = self.lastConnectedDevice ?? self.deviceStore.devices.first {
                    await self.connectAndMirror(device: dev)
                    self.launchAndroidApp(packageName)
                }
            }
        }

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.thermalState = ProcessInfo.processInfo.thermalState
                if self.thermalState == .serious || self.thermalState == .critical {
                    await self.diagnostics.log(.warning, category: "Thermal", "Mac thermal state escalated to \(self.thermalState.rawValue)")
                    if self.settingsManager.settings.enableThermalAdaptiveThrottle {
                        self.showToast("Mac thermals elevated — consider Battery Saver or Balanced profile.")
                    }
                }
            }
        }
    }

    public func startup() {
        discovery.startMonitoring()
        if deviceStore.devices.isEmpty && (ADBBinaryResolver.resolve() == nil || ScrcpyBinaryResolver.resolve() == nil) {
            showOnboardingSheet = true
        }
        if settingsManager.settings.autoConnectDefaultDevice,
           let defaultID = settingsManager.settings.defaultDeviceID,
           let saved = deviceStore.devices.first(where: { $0.id == defaultID }) {
            Task {
                await discovery.refreshNow()
                await connectAndMirror(device: saved)
            }
        }
    }

    public func connectAndMirror(device: AndroidDevice) async {
        await stopStreamingOnly()

        let settings = settingsManager.settings
        runState = .connecting("Connecting to \(device.displayName)…")

        do {
            let connectedDevice = try await connectionManager.connect(to: device)
            lastConnectedDevice = connectedDevice

            if settings.useNativeEmbeddedEngine {
                let engine = ScrcpyNativeEngine(adb: adb, diagnostics: diagnostics)
                engine.delegate = self
                self.nativeEngine = engine
                inputManager.attach(engine: engine)
                inputManager.scrollSensitivity = settings.scrollSensitivity
                isPhysicalScreenOff = settings.turnPhysicalScreenOffOnStart

                try await engine.start(device: connectedDevice, settings: settings)
                clipboardService.start(engine: engine)
                runState = .streamingNative(device: connectedDevice)
                startTelemetryPolling(for: connectedDevice)
                Task { _ = await notificationBridge.connectWithSavedKeychainSecret(device: connectedDevice) }
                // Reduce background discovery polling while actively streaming to save Intel CPU/battery
                discovery.stopMonitoring()
            } else {
                let cfg = ScrcpySessionConfiguration(serial: connectedDevice.serial, windowTitle: connectedDevice.displayName, settings: settings)
                try await subprocessRunner.start(configuration: cfg, onLog: { _ in }, onExit: { [weak self] code in
                    Task { @MainActor [weak self] in
                        self?.runState = code == 0 ? .idle : .error(.wifiInterrupted)
                    }
                })
                isPhysicalScreenOff = settings.turnPhysicalScreenOffOnStart
                runState = .streamingSubprocess(device: connectedDevice)
            }
        } catch let err as MirroringError {
            runState = .error(err)
        } catch {
            runState = .error(.processFailed(command: "connect", exitCode: -1, stderr: error.localizedDescription))
        }
    }

    public func disconnect() async {
        await pauseAndStopStream(reason: "User disconnected")
        if !settingsManager.settings.forwardNotificationsWhenWindowClosed {
            await notificationBridge.disconnect()
        }
        connectionManager.markDisconnected()
        runState = .idle
        discovery.startMonitoring()
    }

    private func pauseAndStopStream(reason: String) async {
        await stopStreamingOnly()
        await diagnostics.log(.info, category: "Session", "Stopped streaming: \(reason)")
    }

    private func stopStreamingOnly() async {
        telemetryTask?.cancel()
        telemetryTask = nil
        recordingTimerTask?.cancel()
        recordingTimerTask = nil

        inputManager.releaseAllStuckInputs()
        inputManager.attach(engine: nil)
        clipboardService.stop()

        if isRecording, let engine = nativeEngine {
            if let savedURL = try? await engine.stopRecording() {
                showToast("Recording saved: \(savedURL.lastPathComponent)")
            }
            isRecording = false
            recordingElapsedSeconds = 0
        }

        if let engine = nativeEngine {
            if settingsManager.settings.disconnectDisplayBehavior == .restorePrevious && isPhysicalScreenOff {
                engine.sendControl(.setDisplayPower(on: true))
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            await engine.stop()
            nativeEngine = nil
        }
        await subprocessRunner.stop()
        metalRenderer?.clear(in: canvasView)
        isPhysicalScreenOff = false
    }

    // MARK: - Remote Actions & Toolbar

    public func togglePhysicalDisplay() {
        let nextOff = !isPhysicalScreenOff
        isPhysicalScreenOff = nextOff
        nativeEngine?.sendControl(.setDisplayPower(on: !nextOff))
        stats.physicalDisplayState = nextOff ? .physicalScreenOffMirroring : .physicalScreenOn
        showToast(nextOff ? "Phone physical display turned off" : "Phone physical display turned on")
    }

    public func sendHome() {
        sendKeyTap(.home)
    }

    public func sendBack() {
        nativeEngine?.sendControl(.backOrScreenOn(action: .down))
        nativeEngine?.sendControl(.backOrScreenOn(action: .up))
    }

    public func sendRecentApps() {
        sendKeyTap(.appSwitch)
    }

    public func sendVolumeUp() {
        sendKeyTap(.volumeUp)
    }

    public func sendVolumeDown() {
        sendKeyTap(.volumeDown)
    }

    public func expandNotificationShade() {
        nativeEngine?.sendControl(.expandNotificationPanel)
    }

    public func expandQuickSettings() {
        nativeEngine?.sendControl(.expandSettingsPanel)
    }

    public func rotateDevice() {
        nativeEngine?.sendControl(.rotateDevice)
    }

    public func toggleMuteAudio() {
        settingsManager.settings.audioMuted.toggle()
        nativeEngine?.setAudioVolume(settingsManager.settings.audioVolume, muted: settingsManager.settings.audioMuted)
    }

    public func applyAudioSettings() {
        nativeEngine?.setAudioVolume(settingsManager.settings.audioVolume, muted: settingsManager.settings.audioMuted)
    }

    public func takeScreenshot() {
        guard let pixelBuffer = nativeEngine?.latestPixelBuffer() else {
            showToast("No active video frame available to capture.")
            return
        }
        let devName = connectionManager.activeDevice?.displayName ?? "Android"
        do {
            let url = try ScreenshotCapture.saveScreenshot(
                from: pixelBuffer,
                deviceName: devName,
                directoryPath: settingsManager.settings.screenshotDirectoryPath,
                copyToClipboard: true
            )
            showToast("Screenshot saved & copied: \(url.lastPathComponent)")
        } catch {
            showToast("Screenshot failed: \(error.localizedDescription)")
        }
    }

    public func toggleScreenRecording() {
        guard let engine = nativeEngine else {
            showToast("Screen recording requires the native video engine.")
            return
        }
        if isRecording {
            Task {
                recordingTimerTask?.cancel()
                recordingTimerTask = nil
                if let url = try? await engine.stopRecording() {
                    showToast("Saved MP4: \(url.lastPathComponent)")
                }
                isRecording = false
                recordingElapsedSeconds = 0
            }
        } else {
            let devName = connectionManager.activeDevice?.displayName ?? "Android"
            let bitrate = Int(settingsManager.settings.recordingQualityBitrateMbps * 1_000_000.0)
            do {
                _ = try engine.startRecording(
                    directoryPath: settingsManager.settings.recordingDirectoryPath,
                    deviceName: devName,
                    bitrateBps: bitrate,
                    includeAudio: settingsManager.settings.includeAudioInRecordings
                )
                isRecording = true
                recordingElapsedSeconds = 0
                recordingTimerTask = Task { [weak self] in
                    while let self, !Task.isCancelled, self.isRecording {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        self.recordingElapsedSeconds += 1
                    }
                }
            } catch {
                showToast("Failed to start recording: \(error.localizedDescription)")
            }
        }
    }

    public func handleDroppedFiles(_ urls: [URL]) {
        guard let serial = connectionManager.activeDevice?.serial ?? lastConnectedDevice?.serial else {
            showToast("Connect a device before dropping files.")
            return
        }
        fileTransferManager.enqueueUpload(
            urls: urls,
            serial: serial,
            androidDestinationDir: settingsManager.settings.androidTransferDirectory
        )
        showFileTransferSheet = true
        showToast("Sending \(urls.count) item(s) to \(settingsManager.settings.androidTransferDirectory)")
    }

    public func loadLaunchableApps() async {
        guard let device = connectionManager.activeDevice ?? lastConnectedDevice,
              let assets = ScrcpyBinaryResolver.resolve() else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }
        if !notificationBridge.companionAppsWithIcons.isEmpty {
            self.launchableApps = notificationBridge.companionAppsWithIcons
            return
        }
        do {
            let apps = try await AndroidAppService.listLaunchableApps(
                serial: device.serial,
                serverJarPath: assets.serverJarURL.path,
                adb: adb
            )
            self.launchableApps = apps
        } catch {
            showToast("Could not retrieve installed apps: \(error.localizedDescription)")
        }
    }

    public func launchAndroidApp(_ packageName: String) {
        guard PathValidator.isValidPackageName(packageName) else { return }
        settingsManager.recordAppLaunch(packageName)
        nativeEngine?.sendControl(.startApp(packageName))
        showAppLauncher = false
    }

    public func performShortcutAction(_ action: ShortcutBinding.Action) async {
        switch action {
        case .copy:
            clipboardService.requestAndroidClipboard(copyKey: .copy)
        case .cut:
            clipboardService.requestAndroidClipboard(copyKey: .cut)
        case .paste:
            clipboardService.pushCurrentMacClipboardToAndroid(andPaste: true)
        case .selectAll:
            if let engine = nativeEngine {
                let meta = AndroidMetaState([.ctrlOn, .ctrlLeftOn]).rawValue
                engine.sendControl(.injectKeycode(action: .down, keycode: AndroidKeyCode.a.rawValue, repeatCount: 0, metaState: meta))
                engine.sendControl(.injectKeycode(action: .up, keycode: AndroidKeyCode.a.rawValue, repeatCount: 0, metaState: meta))
            }
        case .androidHome:
            sendHome()
        case .androidBack:
            sendBack()
        case .recentApps:
            sendRecentApps()
        case .togglePhysicalScreen:
            togglePhysicalDisplay()
        case .disconnect:
            await disconnect()
        case .takeScreenshot:
            takeScreenshot()
        case .toggleRecording:
            toggleScreenRecording()
        case .openAppLauncher:
            showAppLauncher.toggle()
            if showAppLauncher && launchableApps.isEmpty {
                await loadLaunchableApps()
            }
        }
    }

    private func sendKeyTap(_ key: AndroidKeyCode) {
        nativeEngine?.sendControl(.injectKeycode(action: .down, keycode: key.rawValue, repeatCount: 0, metaState: 0))
        nativeEngine?.sendControl(.injectKeycode(action: .up, keycode: key.rawValue, repeatCount: 0, metaState: 0))
    }

    private func startTelemetryPolling(for device: AndroidDevice) {
        telemetryTask?.cancel()
        telemetryTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                if let battery = try? await self.adb.fetchBatteryInfo(serial: device.serial) {
                    self.stats.batteryPercent = battery.level
                    self.stats.isCharging = battery.isCharging
                }
                if let powerState = try? await self.adb.fetchPowerAndLockState(serial: device.serial) {
                    self.stats.physicalDisplayState = powerState.inferredPhysicalState(isMirroringWithScreenOff: self.isPhysicalScreenOff)
                }
                self.stats.connectionQuality = self.connectionManager.quality
                self.stats.roundTripLatencyMs = self.connectionManager.roundTripLatencyMs
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    public func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if self.toastMessage == text {
                self.toastMessage = nil
            }
        }
    }
}

extension SessionManager: ScrcpySessionDelegate {
    nonisolated public func scrcpyEngine(_ engine: ScrcpyNativeEngine, didConnectDeviceName deviceName: String, initialSize: CGSize) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.videoSize = initialSize
            self.inputManager.updateVideoSize(initialSize)
            self.updateWindowAspectRatio(for: initialSize)
        }
    }

    nonisolated public func scrcpyEngine(_ engine: ScrcpyNativeEngine, didChangeVideoSize size: CGSize) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.videoSize = size
            self.inputManager.updateVideoSize(size)
            self.updateWindowAspectRatio(for: size)
        }
    }

    nonisolated public func scrcpyEngine(_ engine: ScrcpyNativeEngine, didDecodeVideoFrame frame: DecodedVideoFrame) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.metalRenderer?.enqueueFrame(frame.pixelBuffer, in: self.canvasView)
        }
    }

    nonisolated public func scrcpyEngine(_ engine: ScrcpyNativeEngine, didUpdateStats stats: SessionStats) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            var merged = stats
            merged.batteryPercent = self.stats.batteryPercent
            merged.isCharging = self.stats.isCharging
            merged.connectionQuality = self.connectionManager.quality
            merged.roundTripLatencyMs = self.connectionManager.roundTripLatencyMs
            if self.stats.physicalDisplayState == .secureLockScreen {
                merged.physicalDisplayState = .secureLockScreen
            }
            self.stats = merged
        }
    }

    nonisolated public func scrcpyEngine(_ engine: ScrcpyNativeEngine, didReceiveClipboardText text: String) {
        Task { @MainActor [weak self] in
            self?.clipboardService.handleAndroidClipboard(text)
        }
    }

    nonisolated public func scrcpyEngine(_ engine: ScrcpyNativeEngine, didTerminateWithError error: MirroringError?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let activeErr = error
            await self.pauseAndStopStream(reason: activeErr?.title ?? "Stream closed")
            if let activeErr, case .wifiInterrupted = activeErr,
               (self.lastConnectedDevice?.transport == .wifi || self.lastConnectedDevice?.transport == .hotspot) {
                self.runState = .reconnecting("Wi-Fi interrupted — attempting automatic recovery…")
                self.connectionManager.attemptRecovery(reason: "Wi-Fi Drop")
            } else if let activeErr {
                self.runState = .error(activeErr)
            } else {
                self.runState = .idle
                self.discovery.startMonitoring()
            }
        }
    }

    private func updateWindowAspectRatio(for videoSize: CGSize) {
        guard let window = mainWindow, runState.isMirroring else { return }
        guard videoSize.width > 0, videoSize.height > 0 else { return }
        let ratio = videoSize.width / videoSize.height
        window.contentAspectRatio = videoSize
        var frame = window.frame
        let targetHeight = max(460.0, min(860.0, frame.height))
        let targetWidth = max(300.0, (targetHeight * ratio).rounded())
        if abs(frame.width - targetWidth) > 40 {
            frame.size = NSSize(width: targetWidth, height: targetHeight)
            window.setFrame(frame, display: true, animate: true)
        }
    }
}
