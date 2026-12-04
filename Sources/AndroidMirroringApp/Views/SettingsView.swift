import ADBKit
import AppKit
import MirroringCore
import ScrcpyKit
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var session: SessionManager
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var deviceStore: PairedDeviceStore

    public init(session: SessionManager) {
        self.session = session
        self.settingsManager = session.settingsManager
        self.deviceStore = session.deviceStore
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            displayTab
                .tabItem { Label("Display", systemImage: "display") }
            audioTab
                .tabItem { Label("Audio", systemImage: "speaker.wave.2") }
            inputTab
                .tabItem { Label("Input", systemImage: "keyboard") }
            devicesTab
                .tabItem { Label("Devices", systemImage: "iphone") }
            notificationsTab
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
            securityTab
                .tabItem { Label("Privacy & Security", systemImage: "lock.shield") }
            advancedTab
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
        }
        .padding(16)
        .frame(width: 650, height: 470)
    }

    private var generalTab: some View {
        Form {
            Toggle("Launch Android Mirroring at login", isOn: $settingsManager.settings.launchAtLogin)
            Toggle("Automatically connect default device on launch", isOn: $settingsManager.settings.autoConnectDefaultDevice)
            Picker("Default Device", selection: Binding(
                get: { settingsManager.settings.defaultDeviceID ?? "" },
                set: { settingsManager.settings.defaultDeviceID = $0.isEmpty ? nil : $0 }
            )) {
                Text("None").tag("")
                ForEach(deviceStore.devices) { dev in
                    Text(dev.displayName).tag(dev.id)
                }
            }
            Picker("Appearance", selection: $settingsManager.settings.appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { app in
                    Text(app.title).tag(app)
                }
            }
            Toggle("Always on top", isOn: $settingsManager.settings.alwaysOnTop)
            Toggle("Floating compact bezel", isOn: $settingsManager.settings.floatingMode)
            Toggle("Use native VideoToolbox + Metal embedded window", isOn: $settingsManager.settings.useNativeEmbeddedEngine)
        }
        .modifier(GroupedFormCompat())
    }

    private var displayTab: some View {
        Form {
            Picker("Performance Profile", selection: $settingsManager.settings.performanceProfile) {
                ForEach(PerformanceProfile.allCases, id: \.self) { prof in
                    Text("\(prof.title) — \(prof.summary)").tag(prof)
                }
            }
            if settingsManager.settings.performanceProfile == .custom {
                Stepper("Max Dimension: \(settingsManager.settings.customMaxDimension) px", value: $settingsManager.settings.customMaxDimension, in: 480...3840, step: 160)
                Stepper("Frame Rate: \(settingsManager.settings.customMaxFPS) FPS", value: $settingsManager.settings.customMaxFPS, in: 15...120, step: 15)
                Slider(value: $settingsManager.settings.customBitrateMbps, in: 1...32, step: 1) {
                    Text("Bitrate: \(Int(settingsManager.settings.customBitrateMbps)) Mbps")
                }
            }
            Picker("Video Codec", selection: $settingsManager.settings.videoCodec) {
                ForEach(VideoCodecType.allCases, id: \.self) { codec in
                    Text(codec.displayName).tag(codec)
                }
            }
            Toggle("Hardware-accelerated VideoToolbox decoding", isOn: $settingsManager.settings.enableHardwareAcceleration)
            Toggle("Software decoding fallback on decoder errors", isOn: $settingsManager.settings.softwareFallbackEnabled)
            Toggle("Turn physical Android screen off when session begins", isOn: $settingsManager.settings.turnPhysicalScreenOffOnStart)
            Toggle("Keep Android awake while plugged in", isOn: $settingsManager.settings.keepDeviceAwakeWhilePluggedIn)
            Picker("On Disconnect Display Behavior", selection: $settingsManager.settings.disconnectDisplayBehavior) {
                ForEach(DisplayDisconnectBehavior.allCases, id: \.self) { b in
                    Text(b.title).tag(b)
                }
            }
            Toggle("Intel thermal adaptive warning", isOn: $settingsManager.settings.enableThermalAdaptiveThrottle)
        }
        .modifier(GroupedFormCompat())
    }

    private var audioTab: some View {
        Form {
            Toggle("Forward Android audio to Mac", isOn: $settingsManager.settings.audioForwardingEnabled)
            Picker("Audio Codec", selection: $settingsManager.settings.audioCodec) {
                ForEach(AudioCodecType.allCases, id: \.self) { codec in
                    Text(codec.displayName).tag(codec)
                }
            }
            Slider(value: $settingsManager.settings.audioVolume, in: 0...1) {
                Text("Volume (\(Int(settingsManager.settings.audioVolume * 100))%)")
            }
            .onChange(of: settingsManager.settings.audioVolume) { _ in
                session.applyAudioSettings()
            }
            Toggle("Mute Audio", isOn: $settingsManager.settings.audioMuted)
                .onChange(of: settingsManager.settings.audioMuted) { _ in
                    session.applyAudioSettings()
                }
            Text("Audio forwarding uses Android 11+ playback capture and plays through active Mac speakers, headphones, or AirPods without activating the Android microphone.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .modifier(GroupedFormCompat())
    }

    private var inputTab: some View {
        Form {
            Picker("Keyboard Input Mode", selection: $settingsManager.settings.keyboardInputMode) {
                ForEach(KeyboardInputMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Slider(value: $settingsManager.settings.scrollSensitivity, in: 0.25...2.5, step: 0.25) {
                Text("Scroll Sensitivity (\(String(format: "%.2fx", settingsManager.settings.scrollSensitivity)))")
            }
            .onChange(of: settingsManager.settings.scrollSensitivity) { val in
                session.inputManager.scrollSensitivity = val
            }
            Toggle("Bidirectional Clipboard Synchronization", isOn: $settingsManager.settings.clipboardSyncEnabled)

            Section("Keyboard Shortcuts") {
                ForEach(settingsManager.settings.shortcuts) { binding in
                    HStack {
                        Text(binding.action.title)
                        Spacer()
                        Text(binding.displayString)
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                    }
                }
            }
        }
        .modifier(GroupedFormCompat())
    }

    private var devicesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Paired Android Devices").font(.headline)
                Spacer()
                Button("Add / Pair Device…") {
                    session.showOnboardingSheet = true
                }
                .buttonStyle(.borderedProminent)
            }
            List {
                ForEach(deviceStore.devices) { dev in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(dev.displayName).font(.subheadline.bold())
                            Text("\(dev.serial) · \(dev.transport.rawValue) · Android \(dev.androidVersion.isEmpty ? "—" : dev.androidVersion)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Connect") {
                            Task { await session.connectAndMirror(device: dev) }
                        }
                        Button("Forget", role: .destructive) {
                            Task {
                                await session.connectionManager.pairingManager.forgetDevice(dev)
                                deviceStore.removeDevice(id: dev.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private var notificationsTab: some View {
        NotificationsSettingsTab(session: session, settingsManager: settingsManager)
    }

    private var securityTab: some View {
        Form {
            Picker("When Mac Locks", selection: $settingsManager.settings.macLockPolicy) {
                ForEach(MacLockSecurityPolicy.allCases, id: \.self) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            Toggle("Require Mac authentication for sensitive actions", isOn: $settingsManager.settings.requireMacAuthToRevealSensitiveSettings)
            Button("Revoke All Saved Devices & Companion Secrets", role: .destructive) {
                Task {
                    for dev in deviceStore.devices {
                        await session.connectionManager.pairingManager.forgetDevice(dev)
                    }
                    deviceStore.clearAll()
                    await DiagnosticsManager.shared.clear()
                }
            }
        }
        .modifier(GroupedFormCompat())
    }

    private var advancedTab: some View {
        AdvancedSettingsTab(session: session)
    }
}

private struct AdvancedSettingsTab: View {
    @ObservedObject var session: SessionManager
    @State private var logs: [DiagnosticsManager.Entry] = []
    @State private var adbVer = "Checking…"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text("scrcpy Pinned Protocol: v\(ScrcpyVersion.pinned)").font(.caption.bold())
                    Text("ADB: \(adbVer)").font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Button("Export Sanitized Report…") { exportReport() }
                Button("Reset Settings", role: .destructive) {
                    session.settingsManager.resetToDefaults()
                }
            }
            List(logs) { entry in
                Text("[\(entry.level.rawValue)] [\(entry.category)] \(entry.message)")
                    .font(.system(.caption2, design: .monospaced))
            }
        }
        .task {
            logs = await DiagnosticsManager.shared.recentEntries()
            adbVer = (try? await ADBManager.shared.versionString().components(separatedBy: .newlines).first) ?? "Unavailable"
        }
    }

    private func exportReport() {
        Task {
            let report = await DiagnosticsManager.shared.exportSanitizedReport(
                capabilities: session.capabilities,
                dependencyVersions: [
                    "scrcpy": ScrcpyVersion.pinned,
                    "adb": adbVer,
                ]
            )
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "AndroidMirroring-Diagnostics.txt"
            if panel.runModal() == .OK, let url = panel.url {
                try? report.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}

private struct GroupedFormCompat: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 13.0, *) {
            content.formStyle(.grouped)
        } else {
            content.padding(14)
        }
    }
}

private struct NotificationsSettingsTab: View {
    @ObservedObject var session: SessionManager
    @ObservedObject var settingsManager: SettingsManager
    @State private var tokenInput = ""
    @State private var companionStatus: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Form {
                    Toggle("Forward Android notifications via Companion app", isOn: $settingsManager.settings.notificationsEnabled)
                    Toggle("Receive notifications while mirroring window is closed", isOn: $settingsManager.settings.forwardNotificationsWhenWindowClosed)
                    Toggle("Hide sensitive / OTP notification bodies", isOn: $settingsManager.settings.hideSensitiveNotificationContent)
                }
                .modifier(GroupedFormCompat())

                GroupBox("Optional Android Companion App") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Circle()
                                .fill(session.notificationBridge.isCompanionConnected ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8)
                            Text(session.notificationBridge.isCompanionConnected ? "Companion Connected & Authenticated" : "Companion Disconnected")
                                .font(.subheadline.bold())
                            Spacer()
                            Button("Install Companion APK") {
                                installCompanion()
                            }
                            .disabled(session.connectionManager.activeDevice == nil)
                        }

                        HStack {
                            SecureField("Paste 64-hex token shown in Android Companion app", text: $tokenInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Connect Companion") {
                                connectCompanion()
                            }
                            .disabled(session.connectionManager.activeDevice == nil || tokenInput.count < 64)
                        }
                        if let companionStatus {
                            Text(companionStatus).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .padding(6)
                }

                if !session.launchableApps.isEmpty {
                    GroupBox("Per-App Notification Muting") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(session.launchableApps.prefix(20)) { app in
                                Toggle(app.appName, isOn: Binding(
                                    get: { !settingsManager.settings.mutedNotificationPackages.contains(app.packageName) },
                                    set: { enabled in
                                        if enabled {
                                            settingsManager.settings.mutedNotificationPackages.remove(app.packageName)
                                        } else {
                                            settingsManager.settings.mutedNotificationPackages.insert(app.packageName)
                                        }
                                    }
                                ))
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(4)
        }
    }

    private func installCompanion() {
        guard let dev = session.connectionManager.activeDevice else { return }
        companionStatus = "Installing AndroidCompanion.apk…"
        Task {
            do {
                try await session.notificationBridge.client.installCompanion(on: dev.serial)
                companionStatus = "Installed! Grant Notification Access in Android Companion and paste the 64-hex pairing token."
            } catch {
                companionStatus = error.localizedDescription
            }
        }
    }

    private func connectCompanion() {
        guard let dev = session.connectionManager.activeDevice else { return }
        companionStatus = "Authenticating Companion…"
        Task {
            do {
                try await session.notificationBridge.connect(device: dev, pairingTokenHex: tokenInput.trimmingCharacters(in: .whitespacesAndNewlines))
                companionStatus = "Companion authenticated & connected!"
                tokenInput = ""
            } catch {
                companionStatus = error.localizedDescription
            }
        }
    }
}
