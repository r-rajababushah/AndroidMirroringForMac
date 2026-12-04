import ADBKit
import AppKit
import Combine
import Foundation
import MirroringCore

@MainActor
public final class ConnectionManager: ObservableObject {
    @Published public private(set) var phase: ConnectionPhase = .idle
    @Published public private(set) var quality: ConnectionQuality = .unknown
    @Published public private(set) var roundTripLatencyMs: Double?
    @Published public private(set) var activeDevice: AndroidDevice?

    public let discovery: DeviceDiscoveryManager
    public let pairingManager: DevicePairingManager
    private let adb: ADBManager
    private let deviceStore: PairedDeviceStore
    private let settingsManager: SettingsManager
    private let diagnostics: DiagnosticsManager

    private var connectionTask: Task<Void, Never>?
    private var qualityMonitorTask: Task<Void, Never>?
    nonisolated(unsafe) private var sleepWakeObservers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var lockUnlockObservers: [NSObjectProtocol] = []
    private var lastAttemptedDevice: AndroidDevice?
    private var wasConnectedBeforeSleep = false

    public var onShouldResumeSessionAfterWake: ((AndroidDevice) async -> Void)?
    public var onShouldPauseForSleepOrLock: ((String) async -> Void)?
    public var onShouldTerminateForLock: (() async -> Void)?

    public init(
        discovery: DeviceDiscoveryManager,
        adb: ADBManager = .shared,
        deviceStore: PairedDeviceStore = .shared,
        settingsManager: SettingsManager = .shared,
        diagnostics: DiagnosticsManager = .shared
    ) {
        self.discovery = discovery
        self.adb = adb
        self.pairingManager = DevicePairingManager(adb: adb, diagnostics: diagnostics)
        self.deviceStore = deviceStore
        self.settingsManager = settingsManager
        self.diagnostics = diagnostics
        registerSystemLifecycleObservers()
    }

    deinit {
        for token in sleepWakeObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        for token in lockUnlockObservers {
            DistributedNotificationCenter.default().removeObserver(token)
        }
    }

    public func connect(to device: AndroidDevice, allowRetry: Bool = true) async throws -> AndroidDevice {
        connectionTask?.cancel()
        lastAttemptedDevice = device
        phase = .connecting(deviceName: device.displayName)

        let maxAttempts = allowRetry ? ConnectionRecoveryPolicy.defaultMaxAttempts : 1
        var lastError: MirroringError = .deviceNotFound(serial: device.serial)

        for attempt in 1...maxAttempts {
            try Task.checkCancellation()
            if attempt > 1 {
                phase = .reconnecting(attempt: attempt - 1, maxAttempts: maxAttempts - 1, reason: lastError.title)
                let delay = ConnectionRecoveryPolicy.retryDelayNanoseconds(attempt: attempt - 1)
                try await Task.sleep(nanoseconds: delay)
                await discovery.refreshNow()
            }

            do {
                let resolved: AndroidDevice
                if device.adbState.isAuthorizedAndOnline &&
                   discovery.attachedADBDevices.contains(where: { $0.serial == device.serial && $0.adbState.isAuthorizedAndOnline }) {
                    resolved = try await adb.enrichDeviceDetails(device)
                } else {
                    resolved = try await pairingManager.reconnectSavedDevice(
                        device,
                        attachedDevices: discovery.attachedADBDevices,
                        mdnsServices: discovery.mdnsConnectServices,
                        currentHotspotGatewayIP: discovery.detectedHotspotGateway?.gatewayIP
                    )
                }

                var saved = resolved
                saved.lastConnectedAt = Date()
                deviceStore.upsertPairedDevice(saved)
                activeDevice = saved
                lastAttemptedDevice = saved
                phase = .connected(device: saved)
                startQualityMonitor(for: saved)
                await diagnostics.log(.info, category: "Connection", "Connected to \(saved.displayName) via \(saved.transport.rawValue)")
                return saved
            } catch is CancellationError {
                phase = .idle
                throw MirroringError.cancelled
            } catch let err as MirroringError {
                lastError = err
                if case .unauthorizedDevice = err { break }
                if case .incorrectPairingCode = err { break }
            } catch {
                lastError = .processFailed(command: "connect", exitCode: -1, stderr: error.localizedDescription)
            }
        }

        phase = .failed(lastError)
        throw lastError
    }

    public func cancelConnection() {
        connectionTask?.cancel()
        connectionTask = nil
        qualityMonitorTask?.cancel()
        qualityMonitorTask = nil
        activeDevice = nil
        phase = .idle
    }

    public func markDisconnected() {
        qualityMonitorTask?.cancel()
        qualityMonitorTask = nil
        activeDevice = nil
        quality = .unknown
        roundTripLatencyMs = nil
        phase = .idle
    }

    public func attemptRecovery(reason: String) {
        guard let target = lastAttemptedDevice else { return }
        connectionTask?.cancel()
        connectionTask = Task { [weak self] in
            guard let self else { return }
            self.phase = .reconnecting(attempt: 1, maxAttempts: ConnectionRecoveryPolicy.defaultMaxAttempts - 1, reason: reason)
            await self.adb.reconnectOffline()
            await self.discovery.refreshNow()
            if let device = try? await self.connect(to: target, allowRetry: true) {
                await self.onShouldResumeSessionAfterWake?(device)
            }
        }
    }

    private func startQualityMonitor(for device: AndroidDevice) {
        qualityMonitorTask?.cancel()
        if device.transport == .usb {
            quality = .wired
            roundTripLatencyMs = nil
            return
        }
        qualityMonitorTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let start = CFAbsoluteTimeGetCurrent()
                let pingResult = try? await self.adb.shell(serial: device.serial, arguments: ["true"], timeoutSeconds: 4)
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                if let pingResult, pingResult.exitCode == 0 {
                    self.roundTripLatencyMs = elapsedMs
                    self.quality = ConnectionRecoveryPolicy.classifyQuality(transport: device.transport, roundTripMs: elapsedMs)
                } else {
                    self.quality = .poor
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func registerSystemLifecycleObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let willSleep = wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .connected = self.phase {
                    self.wasConnectedBeforeSleep = true
                    await self.diagnostics.log(.info, category: "Lifecycle", "Mac entering sleep; pausing active session")
                    await self.onShouldPauseForSleepOrLock?("Mac Sleep")
                }
            }
        }
        let didWake = wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.wasConnectedBeforeSleep else { return }
                self.wasConnectedBeforeSleep = false
                await self.diagnostics.log(.info, category: "Lifecycle", "Mac woke from sleep; attempting wireless recovery")
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self.attemptRecovery(reason: "Mac Sleep/Wake")
            }
        }
        sleepWakeObservers = [willSleep, didWake]

        let distCenter = DistributedNotificationCenter.default()
        let locked = distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let policy = self.settingsManager.settings.macLockPolicy
                guard case .connected = self.phase else { return }
                switch policy {
                case .disconnectOnLock:
                    await self.diagnostics.log(.info, category: "Security", "Mac locked — disconnecting session per policy")
                    await self.onShouldTerminateForLock?()
                case .suspendAndRequireAuth:
                    self.phase = .suspendedForMacLock
                    await self.diagnostics.log(.info, category: "Security", "Mac locked — suspending session")
                    await self.onShouldPauseForSleepOrLock?("Mac Screen Locked")
                case .stayConnected:
                    break
                }
            }
        }
        let unlocked = distCenter.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if case .suspendedForMacLock = self.phase {
                    let authed = await AuthenticationManager.shared.authenticateUser(reason: "Resume Android Mirroring session")
                    if authed, let target = self.lastAttemptedDevice {
                        self.attemptRecovery(reason: "Resuming after Mac unlock")
                        _ = target
                    } else {
                        self.phase = .idle
                    }
                }
            }
        }
        lockUnlockObservers = [locked, unlocked]
    }
}
