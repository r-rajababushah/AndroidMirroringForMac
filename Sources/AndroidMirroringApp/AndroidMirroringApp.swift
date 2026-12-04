import ADBKit
import AppKit
import Combine
import MirroringCore
import ScrcpyKit
import SwiftUI

@MainActor
final class Phase1Coordinator: ObservableObject {
    @Published var capabilities: HostCapabilities
    @Published var devices: [AndroidDevice] = []
    @Published var selectedDeviceID: String?
    @Published var isConnected = false
    @Published var statusText = "Ready"
    @Published var lastError: MirroringError?
    @Published var adbAvailable = false
    @Published var scrcpyAvailable = false

    let settingsManager = SettingsManager.shared
    private let adb = ADBManager.shared
    private let subprocessRunner = SubprocessScrcpyRunner()

    init() {
        self.capabilities = SystemCapabilityProbe.detect()
        Task { await refreshEnvironmentAndDevices() }
    }

    func refreshEnvironmentAndDevices() async {
        adbAvailable = ADBBinaryResolver.resolve() != nil
        scrcpyAvailable = ScrcpyBinaryResolver.resolve()?.scrcpyBinaryURL != nil

        do {
            let list = try await adb.listDevices()
            var enriched: [AndroidDevice] = []
            for dev in list {
                let updated = (try? await adb.enrichDeviceDetails(dev)) ?? dev
                enriched.append(updated)
            }
            devices = enriched
            if selectedDeviceID == nil {
                selectedDeviceID = enriched.first(where: { $0.adbState.isAuthorizedAndOnline })?.id ?? enriched.first?.id
            }
            lastError = nil
        } catch let err as MirroringError {
            lastError = err
        } catch {
            lastError = .processFailed(command: "adb devices", exitCode: -1, stderr: error.localizedDescription)
        }
    }

    func connectSelectedSubprocess() async {
        guard let dev = devices.first(where: { $0.id == selectedDeviceID }) else {
            lastError = .deviceNotFound(serial: nil)
            return
        }
        guard dev.adbState.isAuthorizedAndOnline else {
            lastError = dev.adbState == .unauthorized ? .unauthorizedDevice(serial: dev.serial) : .deviceNotFound(serial: dev.serial)
            return
        }
        let cfg = ScrcpySessionConfiguration(
            serial: dev.serial,
            windowTitle: dev.displayName,
            settings: settingsManager.settings
        )
        do {
            statusText = "Starting scrcpy session…"
            try await subprocessRunner.start(configuration: cfg, onLog: { line in
                Task { @MainActor in
                    self.statusText = line
                }
            }, onExit: { code in
                Task { @MainActor in
                    self.isConnected = false
                    self.statusText = code == 0 ? "Disconnected" : "Session ended (exit \(code))"
                }
            })
            isConnected = true
            lastError = nil
        } catch let err as MirroringError {
            lastError = err
        } catch {
            lastError = .processFailed(command: "scrcpy", exitCode: -1, stderr: error.localizedDescription)
        }
    }

    func disconnect() async {
        await subprocessRunner.stop()
        isConnected = false
        statusText = "Disconnected"
    }
}

@main
struct AndroidMirroringApp: App {
    @StateObject private var coordinator = Phase1Coordinator()

    var body: some Scene {
        WindowGroup("Android Mirroring") {
            VStack(alignment: .leading, spacing: 14) {
                Text("Android Mirroring (Phase 1 Core)")
                    .font(.title2.bold())
                Text("\(coordinator.capabilities.macModelIdentifier) · \(coordinator.capabilities.cpuBrand) · macOS \(coordinator.capabilities.macOSVersionString)")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack {
                    Label(coordinator.adbAvailable ? "ADB Ready" : "ADB Missing", systemImage: coordinator.adbAvailable ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(coordinator.adbAvailable ? .green : .red)
                    Label(coordinator.scrcpyAvailable ? "scrcpy v5.0.1 Ready" : "scrcpy Missing", systemImage: coordinator.scrcpyAvailable ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(coordinator.scrcpyAvailable ? .green : .red)
                }

                List(coordinator.devices, selection: $coordinator.selectedDeviceID) { dev in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(dev.displayName).font(.headline)
                            Text("\(dev.serial) · \(dev.transport.rawValue) · \(dev.adbState.rawValue)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .tag(dev.id)
                }
                .frame(minHeight: 160)

                HStack {
                    Button("Refresh Devices") {
                        Task { await coordinator.refreshEnvironmentAndDevices() }
                    }
                    Spacer()
                    if coordinator.isConnected {
                        Button("Disconnect") {
                            Task { await coordinator.disconnect() }
                        }
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button("Connect (Screen Off)") {
                            Task { await coordinator.connectSelectedSubprocess() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(coordinator.selectedDeviceID == nil)
                    }
                }

                if let err = coordinator.lastError {
                    Text("\(err.title): \(err.recoverySuggestion)")
                        .font(.caption)
                        .foregroundColor(.red)
                } else {
                    Text(coordinator.statusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding()
            .frame(minWidth: 520, minHeight: 380)
        }
    }
}
