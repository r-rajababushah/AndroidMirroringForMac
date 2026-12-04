import ADBKit
import AppKit
import MirroringCore
import ScrcpyKit
import SwiftUI

/// Configures the native macOS window chrome for an iPhone Mirroring-inspired minimal floating experience.
public struct WindowChromeConfigurator: NSViewRepresentable {
    let alwaysOnTop: Bool
    let floatingMode: Bool
    let isMirroring: Bool
    let onWindowAvailable: (NSWindow) -> Void

    public func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                applyChrome(to: window)
                onWindowAvailable(window)
            }
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                applyChrome(to: window)
            }
        }
    }

    private func applyChrome(to window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = false
        window.backgroundColor = isMirroring ? .black : .windowBackgroundColor
        window.level = (alwaysOnTop || floatingMode) ? .floating : .normal
        window.collectionBehavior.insert(.fullScreenPrimary)
        if !isMirroring {
            window.contentAspectRatio = .zero
        }
    }
}

public struct MirroringWindowView: View {
    @ObservedObject var session: SessionManager
    @ObservedObject var discovery: DeviceDiscoveryManager
    @ObservedObject var deviceStore: PairedDeviceStore
    @ObservedObject var connectionManager: ConnectionManager
    @ObservedObject var settingsManager: SettingsManager

    @State private var isTopHoverVisible = false
    @State private var renamingDevice: AndroidDevice?
    @State private var renameText = ""
    @State private var hotspotPortInput = "5555"

    public init(session: SessionManager) {
        self.session = session
        self.discovery = session.discovery
        self.deviceStore = session.deviceStore
        self.connectionManager = session.connectionManager
        self.settingsManager = session.settingsManager
    }

    public var body: some View {
        ZStack {
            WindowChromeConfigurator(
                alwaysOnTop: session.settingsManager.settings.alwaysOnTop,
                floatingMode: session.settingsManager.settings.floatingMode,
                isMirroring: session.runState.isMirroring
            ) { window in
                session.mainWindow = window
            }
            .frame(width: 0, height: 0)

            if case .streamingNative = session.runState {
                nativeMirroringSurface
            } else {
                deviceHubView
            }

            if let toast = session.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 18)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isTopHoverVisible)
        .animation(.easeInOut(duration: 0.2), value: session.toastMessage)
        .sheet(isPresented: $session.showOnboardingSheet) {
            OnboardingWizardView(
                discovery: session.discovery,
                pairingManager: session.connectionManager.pairingManager,
                capabilities: session.capabilities
            ) { pairedDevice in
                Task { await session.connectAndMirror(device: pairedDevice) }
            }
        }
        .sheet(isPresented: $session.showAppLauncher) {
            AppLauncherView(session: session)
        }
        .sheet(isPresented: $session.showFileTransferSheet) {
            FileTransferSheetView(session: session, transferManager: session.fileTransferManager)
        }
        .alert("Rename Device", isPresented: Binding(
            get: { renamingDevice != nil },
            set: { if !$0 { renamingDevice = nil } }
        )) {
            TextField("Device Name", text: $renameText)
            Button("Save") {
                if let dev = renamingDevice {
                    deviceStore.renameDevice(id: dev.id, newName: renameText)
                }
                renamingDevice = nil
            }
            Button("Cancel", role: .cancel) { renamingDevice = nil }
        }
    }

    private var nativeMirroringSurface: some View {
        ZStack(alignment: .top) {
            if let renderer = session.metalRenderer {
                MirroringMetalViewRepresentable(
                    renderer: renderer,
                    inputManager: session.inputManager,
                    shortcutsProvider: { session.settingsManager.settings.shortcuts },
                    onViewReady: { view in
                        session.canvasView = view
                    },
                    onDroppedFileURLs: { urls in
                        session.handleDroppedFiles(urls)
                    },
                    onHoverTopRegionChanged: { hovering in
                        isTopHoverVisible = hovering
                    }
                )
                .ignoresSafeArea()
                .accessibilityLabel("Mirrored Android Screen")
                .accessibilityHint("Click, drag, scroll, pinch, or type to interact with your Android phone")
            }

            // Lock screen privacy indicator (never bypasses Android lock screen)
            if session.stats.physicalDisplayState == .secureLockScreen {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                    Text("Phone Locked — Unlock using PIN, pattern, or biometrics")
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThickMaterial, in: Capsule())
                .padding(.top, 52)
            }

            // Recording Indicator Badge
            if session.isRecording {
                HStack {
                    Spacer()
                    HStack(spacing: 6) {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                        Text(String(format: "REC %02d:%02d", session.recordingElapsedSeconds / 60, session.recordingElapsedSeconds % 60))
                            .font(.caption.monospacedDigit().bold())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThickMaterial, in: Capsule())
                    .padding(.top, 12)
                    .padding(.trailing, 14)
                }
            }

            // Hover-Revealed Minimal Top Toolbar
            if isTopHoverVisible || session.showDashboardPopover {
                hoverToolbar
                    .padding(.top, 10)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .contextMenu {
            Button("Android Home") { session.sendHome() }
            Button("Android Back") { session.sendBack() }
            Button("Recent Apps") { session.sendRecentApps() }
            Divider()
            Button(session.isPhysicalScreenOff ? "Turn Phone Screen On" : "Turn Phone Screen Off") {
                session.togglePhysicalDisplay()
            }
            Button("Open Notification Shade") { session.expandNotificationShade() }
            Button("Open Quick Settings") { session.expandQuickSettings() }
            Button("Rotate Orientation") { session.rotateDevice() }
            Divider()
            Button("Take Screenshot") { session.takeScreenshot() }
            Button(session.isRecording ? "Stop Recording" : "Start Screen Recording") { session.toggleScreenRecording() }
            Button("Send Files…") { session.showFileTransferSheet = true }
            Divider()
            Button("Disconnect") { Task { await session.disconnect() } }
        }
    }

    private var hoverToolbar: some View {
        HStack(spacing: 10) {
            toolbarIconButton("house", help: "Home (⌘⌥H)") { session.sendHome() }
            toolbarIconButton("chevron.backward", help: "Back (⌘⌥B)") { session.sendBack() }
            toolbarIconButton("square.on.square", help: "Recent Apps (⌘⌥R)") { session.sendRecentApps() }
            toolbarIconButton("square.grid.2x2", help: "App Launcher (⌘K)") {
                session.showAppLauncher = true
                Task { await session.loadLaunchableApps() }
            }

            Divider().frame(height: 16)

            toolbarIconButton(
                session.isPhysicalScreenOff ? "iphone.slash" : "iphone",
                tint: session.isPhysicalScreenOff ? .green : .primary,
                help: session.isPhysicalScreenOff ? "Physical Screen Off — Click to Wake (⌘⌥P)" : "Physical Screen On — Click to Turn Off (⌘⌥P)"
            ) {
                session.togglePhysicalDisplay()
            }

            toolbarIconButton(
                session.settingsManager.settings.audioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                help: session.settingsManager.settings.audioMuted ? "Unmute Audio" : "Mute Audio"
            ) {
                session.toggleMuteAudio()
            }

            Button {
                session.showDashboardPopover.toggle()
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(qualityColor(connectionManager.quality))
                        .frame(width: 7, height: 7)
                    Text(connectionManager.quality.rawValue)
                        .font(.caption2.weight(.medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Device Dashboard & Session Metrics")
            .popover(isPresented: $session.showDashboardPopover) {
                DeviceDashboardView(session: session)
            }

            Menu {
                Button("Take Screenshot (⌘⇧S)") { session.takeScreenshot() }
                Button(session.isRecording ? "Stop Recording (⌘⇧R)" : "Start MP4 Recording (⌘⇧R)") { session.toggleScreenRecording() }
                Button("File Sharing (Mac ↔ Android)…") { session.showFileTransferSheet = true }
                Divider()
                Button("Notification Shade") { session.expandNotificationShade() }
                Button("Quick Settings") { session.expandQuickSettings() }
                Button("Rotate Device") { session.rotateDevice() }
                Button("Volume Up") { session.sendVolumeUp() }
                Button("Volume Down") { session.sendVolumeDown() }
                Divider()
                Toggle("Always on Top", isOn: $settingsManager.settings.alwaysOnTop)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("More Controls")

            toolbarIconButton("xmark.circle.fill", tint: .red, help: "Disconnect (⌘⌥D)") {
                Task { await session.disconnect() }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThickMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .onHover { hovering in
            isTopHoverVisible = hovering
        }
    }

    private var deviceHubView: some View {
        VStack(spacing: 0) {
            // Top Header
            HStack(spacing: 12) {
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 26))
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Android Mirroring")
                        .font(.title2.bold())
                    Text("\(session.capabilities.macModelIdentifier) · Profile: \(session.settingsManager.settings.performanceProfile.title)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    Task { await discovery.refreshNow() }
                } label: {
                    Label("Scan", systemImage: "arrow.clockwise")
                }
                Button {
                    Task {
                        await session.adb.killServer()
                        await discovery.refreshNow()
                        session.showToast("ADB daemon restarted")
                    }
                } label: {
                    Label("Reset ADB", systemImage: "bolt.horizontal")
                }
                .help("Restart ADB background daemon if USB or Local Network gets stuck")
                Button {
                    session.showOnboardingSheet = true
                } label: {
                    Label("Pair Device", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 26)
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            Divider()

            // Status / Error / Reconnecting Banner
            statusBanner

            // Merged Device List (Paired + Live Connected + mDNS)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !liveAuthorizedDevices.isEmpty {
                        sectionHeader("Ready Now (USB / Active Wi-Fi)")
                        ForEach(liveAuthorizedDevices) { dev in
                            deviceCard(dev, isLive: true)
                        }
                    }

                    if !deviceStore.devices.isEmpty {
                        sectionHeader("Paired Smartphones")
                        ForEach(deviceStore.devices) { saved in
                            deviceCard(saved, isLive: false)
                        }
                    }

                    if !discovery.mdnsConnectServices.isEmpty {
                        sectionHeader("Discovered Over Local Wi-Fi (mDNS)")
                        ForEach(discovery.mdnsConnectServices) { svc in
                            HStack {
                                Image(systemName: "wifi.circle.fill").foregroundColor(.green).font(.title3)
                                VStack(alignment: .leading) {
                                    Text(svc.serviceName).font(.subheadline.bold())
                                    Text("\(svc.host):\(svc.port)").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Connect") {
                                    Task {
                                        let isHotspot = (svc.host == discovery.detectedHotspotGateway?.gatewayIP)
                                        if let dev = try? await session.connectionManager.pairingManager.connectManual(host: svc.host, port: svc.port, isHotspot: isHotspot) {
                                            await session.connectAndMirror(device: dev)
                                        }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        }
                    }

                    if let hotspot = discovery.detectedHotspotGateway {
                        sectionHeader(hotspot.isLikelyPhoneHotspot ? "Phone Hotspot Detected" : "Current Network Gateway (Hotspot Mode)")
                        HStack(spacing: 10) {
                            Image(systemName: "personalhotspot")
                                .font(.title3)
                                .foregroundColor(.green)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Hotspot Gateway: \(hotspot.gatewayIP)")
                                    .font(.subheadline.bold())
                                Text("Interface \(hotspot.interfaceName) · Port 5555 (USB-enabled) or Android Wireless Debugging port")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            TextField("Port", text: $hotspotPortInput)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 68)
                            Button("Connect Hotspot") {
                                let port = Int(hotspotPortInput.trimmingCharacters(in: .whitespaces)) ?? 5555
                                let target = AndroidDevice(
                                    id: "\(hotspot.gatewayIP):\(port)",
                                    serial: "\(hotspot.gatewayIP):\(port)",
                                    model: "Hotspot Phone (\(hotspot.gatewayIP))",
                                    transport: .hotspot,
                                    adbState: .unknown,
                                    ipAddress: hotspot.gatewayIP,
                                    connectionPort: port,
                                    hotspotGatewayIP: hotspot.gatewayIP,
                                    lastHotspotPort: port
                                )
                                Task { await session.connectAndMirror(device: target) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.green.opacity(0.08)))
                    }

                    if liveAuthorizedDevices.isEmpty && deviceStore.devices.isEmpty && discovery.mdnsConnectServices.isEmpty {
                        emptyStateCard
                    }
                }
                .padding(18)
            }
        }
        .frame(minWidth: 460, minHeight: 540)
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch session.runState {
        case .connecting(let msg), .reconnecting(let msg):
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.75)
                Text(msg).font(.caption.bold())
                Spacer()
                Button("Cancel") {
                    session.connectionManager.cancelConnection()
                    Task { await session.disconnect() }
                }
                .font(.caption)
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.12))

        case .error(let err):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
                    Text(err.title).font(.caption.bold())
                    Spacer()
                }
                Text(err.recoverySuggestion).font(.caption2).foregroundColor(.secondary)
            }
            .padding(10)
            .background(Color.red.opacity(0.1))

        case .streamingSubprocess(let dev):
            HStack {
                Image(systemName: "terminal").foregroundColor(.green)
                Text("Mirroring \(dev.displayName) via managed scrcpy fallback").font(.caption.bold())
                Spacer()
                Button("Disconnect") { Task { await session.disconnect() } }
            }
            .padding(10)
            .background(Color.green.opacity(0.12))

        default:
            EmptyView()
        }
    }

    private var liveAuthorizedDevices: [AndroidDevice] {
        discovery.attachedADBDevices
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.bold())
            .foregroundColor(.secondary)
            .textCase(.uppercase)
    }

    private func deviceCard(_ dev: AndroidDevice, isLive: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: dev.transport == .usb ? "cable.connector" : (dev.transport == .hotspot ? "personalhotspot" : "wifi"))
                .font(.title3)
                .foregroundColor(dev.adbState == .unauthorized ? .orange : .accentColor)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(dev.displayName).font(.subheadline.bold())
                Text("\(dev.transport.rawValue) · \(dev.serial)\(dev.androidVersion.isEmpty ? "" : " · Android \(dev.androidVersion)")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()

            if isLive && dev.adbState == .unauthorized {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Action Needed on Phone")
                        .font(.caption.bold())
                        .foregroundColor(.orange)
                    Text("Unlock phone & tap 'Allow USB debugging'")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            } else {
                if dev.transport == .usb && dev.adbState.isAuthorizedAndOnline {
                    Button("Go Wireless") {
                        Task {
                            do {
                                let wireless = try await session.connectionManager.pairingManager.enableWirelessFromUSB(
                                    usbDevice: dev,
                                    macHotspotGatewayIP: discovery.detectedHotspotGateway?.gatewayIP
                                )
                                deviceStore.upsertPairedDevice(wireless)
                                await session.connectAndMirror(device: wireless)
                            } catch let err as MirroringError {
                                session.showToast("\(err.title) — \(err.recoverySuggestion)")
                            } catch {
                                session.showToast(error.localizedDescription)
                            }
                        }
                    }
                    .help("Enable wireless mirroring (works on Wi-Fi and Phone Hotspot) so you can unplug USB")
                }
                Button("Connect") {
                    Task { await session.connectAndMirror(device: dev) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .contextMenu {
            Button("Connect (Screen Off)") {
                session.settingsManager.settings.turnPhysicalScreenOffOnStart = true
                Task { await session.connectAndMirror(device: dev) }
            }
            Button("Connect (Screen On)") {
                session.settingsManager.settings.turnPhysicalScreenOffOnStart = false
                Task { await session.connectAndMirror(device: dev) }
            }
            if dev.transport == .usb && dev.adbState.isAuthorizedAndOnline {
                Button("Enable Hotspot Wireless (USB → 5555)") {
                    Task {
                        if let wireless = try? await session.connectionManager.pairingManager.enableWirelessFromUSB(
                            usbDevice: dev,
                            macHotspotGatewayIP: discovery.detectedHotspotGateway?.gatewayIP
                        ) {
                            deviceStore.upsertPairedDevice(wireless)
                            await session.connectAndMirror(device: wireless)
                        }
                    }
                }
            }
            if let gw = discovery.detectedHotspotGateway?.gatewayIP {
                Button("Connect via Hotspot (\(gw))") {
                    Task {
                        let port = dev.lastHotspotPort ?? 5555
                        if let hotspotDev = try? await session.connectionManager.pairingManager.connectViaHotspot(gatewayIP: gw, port: port) {
                            deviceStore.upsertPairedDevice(hotspotDev)
                            await session.connectAndMirror(device: hotspotDev)
                        }
                    }
                }
            }
            Button("Rename…") {
                renameText = dev.displayName
                renamingDevice = dev
            }
            Button("Set as Default Device") {
                session.settingsManager.settings.defaultDeviceID = dev.id
            }
            Divider()
            Button("Forget Device", role: .destructive) {
                Task {
                    await session.connectionManager.pairingManager.forgetDevice(dev)
                    deviceStore.removeDevice(id: dev.id)
                }
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "wave.3.right.circle")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text("No Android Smartphone Connected")
                .font(.headline)
            Text("Connect via USB or enable Wireless Debugging in Android Developer Options to pair wirelessly without Terminal commands.")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            Button("Setup & Pair Smartphone") {
                session.showOnboardingSheet = true
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func toolbarIconButton(_ symbol: String, tint: Color = .primary, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(tint)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func qualityColor(_ quality: ConnectionQuality) -> Color {
        switch quality {
        case .excellent, .wired: return .green
        case .good: return .mint
        case .fair: return .orange
        case .poor: return .red
        case .unknown: return .gray
        }
    }
}
