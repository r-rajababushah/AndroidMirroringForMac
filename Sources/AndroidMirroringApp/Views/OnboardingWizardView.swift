import ADBKit
import MirroringCore
import ScrcpyKit
import SwiftUI

public struct OnboardingWizardView: View {
    @ObservedObject var discovery: DeviceDiscoveryManager
    let pairingManager: DevicePairingManager
    let capabilities: HostCapabilities
    let onPairedAndReady: (AndroidDevice) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selectedStep = 0
    @State private var hostInput = ""
    @State private var pairingPortInput = ""
    @State private var pairingCodeInput = ""
    @State private var connectionPortInput = ""
    @State private var manualHost = ""
    @State private var manualPort = "5555"
    @State private var isWorking = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var adbResolved: ResolvedBinary? { ADBBinaryResolver.resolve() }
    private var scrcpyAssets: ResolvedScrcpyAssets? { ScrcpyBinaryResolver.resolve() }

    public init(
        discovery: DeviceDiscoveryManager,
        pairingManager: DevicePairingManager,
        capabilities: HostCapabilities,
        onPairedAndReady: @escaping (AndroidDevice) -> Void
    ) {
        self.discovery = discovery
        self.pairingManager = pairingManager
        self.capabilities = capabilities
        self.onPairedAndReady = onPairedAndReady
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TabView(selection: $selectedStep) {
                dependenciesStep.tag(0)
                androidPrepStep.tag(1)
                wirelessPairStep.tag(2)
            }
            .tabViewStyle(.automatic)
            .padding(20)

            Divider()
            footer
        }
        .frame(width: 680, height: 520)
        .onAppear {
            discovery.startMonitoring()
            Task { await discovery.refreshNow() }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 28))
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Welcome to Android Mirroring")
                    .font(.title2.bold())
                Text("Wireless & USB mirroring with physical screen-off mode for macOS")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Picker("", selection: $selectedStep) {
                Text("1. System Check").tag(0)
                Text("2. Phone Setup").tag(1)
                Text("3. Pair & Connect").tag(2)
            }
            .pickerStyle(.segmented)
            .frame(width: 310)
        }
        .padding(18)
        .background(.ultraThinMaterial)
    }

    private var dependenciesStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Host Hardware & Dependencies")
                    .font(.headline)

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        statusRow(
                            title: "ADB Platform Tools",
                            detail: adbResolved.map { "\($0.source) (\($0.url.lastPathComponent))" } ?? "Not found — run Scripts/setup_dependencies.sh",
                            ok: adbResolved != nil
                        )
                        statusRow(
                            title: "Pinned scrcpy Server (v\(ScrcpyVersion.pinned))",
                            detail: scrcpyAssets.map { "\($0.source) — \($0.serverJarURL.lastPathComponent)" } ?? "Missing scrcpy-server v\(ScrcpyVersion.pinned)",
                            ok: scrcpyAssets != nil
                        )
                        statusRow(
                            title: "VideoToolbox Hardware Decode",
                            detail: "H.264: \(capabilities.supportsHardwareH264Decode ? "Hardware" : "Software") · HEVC: \(capabilities.supportsHardwareHEVCDecode ? "Hardware" : "Software")",
                            ok: capabilities.supportsHardwareH264Decode
                        )
                        statusRow(
                            title: "Mac Hardware Profile",
                            detail: "\(capabilities.macModelIdentifier) · \(capabilities.cpuBrand) · \(String(format: "%.0f GB", capabilities.physicalMemoryGB)) RAM",
                            ok: true
                        )
                        statusRow(
                            title: "Local mDNS / Bonjour Discovery",
                            detail: discovery.isMDNSSupported ? "Active on local Wi-Fi network" : "ADB mDNS unavailable; manual IP:port still supported",
                            ok: discovery.isMDNSSupported
                        )
                    }
                    .padding(6)
                }

                GroupBox("Security & Privacy Disclosure") {
                    Text("Android Debugging grants elevated access to screen video, input injection, clipboard, and ADB file transfer. Android Mirroring operates strictly locally over USB or Wi-Fi—no cloud servers, no accounts, and no telemetry. Secure Android lock screens (PIN/password/biometrics) and DRM windows are always respected.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(6)
                }
            }
        }
    }

    private var androidPrepStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Prepare Your Android Smartphone (Android 11+ Recommended)")
                    .font(.headline)

                stepCard(
                    number: "1",
                    title: "Enable Developer Options",
                    detail: "Open Settings → About phone → tap Build number 7 times until 'You are now a developer!' appears."
                )
                stepCard(
                    number: "2",
                    title: "Enable Wireless Debugging (or USB Debugging)",
                    detail: "Open Settings → System → Developer options → enable Wireless debugging (and USB debugging for USB fallback). Ensure your Mac and phone are on the same Wi-Fi network."
                )
                stepCard(
                    number: "3",
                    title: "Important Notes After Reboot or Wi-Fi Switch",
                    detail: "Android automatically disables Wireless Debugging after reboots or some network changes, and randomizes the connection port. Simply re-toggle Wireless Debugging on your phone—Android Mirroring will rediscover the updated port via mDNS."
                )
            }
        }
    }

    private var wirelessPairStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !discovery.attachedADBDevices.isEmpty {
                    GroupBox("USB / Currently Connected Devices") {
                        VStack(spacing: 8) {
                            ForEach(discovery.attachedADBDevices) { dev in
                                HStack {
                                    Image(systemName: dev.transport == .usb ? "cable.connector" : "wifi")
                                    VStack(alignment: .leading) {
                                        Text(dev.displayName).font(.subheadline.bold())
                                        Text("\(dev.serial) · \(dev.adbState.rawValue)").font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if dev.adbState == .unauthorized {
                                        Text("Tap 'Allow' on Phone").font(.caption).foregroundColor(.orange)
                                    } else if dev.adbState.isAuthorizedAndOnline {
                                        if dev.transport == .usb {
                                            Button("Enable Wi-Fi & Pair") {
                                                runEnableWifiFromUSB(dev)
                                            }
                                        }
                                        Button("Use Device") {
                                            onPairedAndReady(dev)
                                            dismiss()
                                        }
                                        .buttonStyle(.borderedProminent)
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                }

                GroupBox("Discovered via mDNS (Android 11+ Wireless Debugging)") {
                    VStack(alignment: .leading, spacing: 8) {
                        if discovery.mdnsPairingServices.isEmpty && discovery.mdnsConnectServices.isEmpty {
                            HStack {
                                ProgressView().scaleEffect(0.7)
                                Text("Listening for Android devices advertising Wireless Debugging…")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("Rescan") {
                                    Task { await discovery.refreshNow() }
                                }
                            }
                        } else {
                            ForEach(discovery.mdnsPairingServices) { svc in
                                HStack {
                                    Image(systemName: "key.radiowaves.forward")
                                        .foregroundColor(.orange)
                                    VStack(alignment: .leading) {
                                        Text("Pairing Ready: \(svc.serviceName)").font(.subheadline.bold())
                                        Text("\(svc.host):\(svc.port)").font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button("Select Pairing Port") {
                                        hostInput = svc.host
                                        pairingPortInput = String(svc.port)
                                    }
                                }
                            }
                            ForEach(discovery.mdnsConnectServices) { svc in
                                HStack {
                                    Image(systemName: "wifi.circle.fill")
                                        .foregroundColor(.green)
                                    VStack(alignment: .leading) {
                                        Text("Ready to Connect: \(svc.serviceName)").font(.subheadline.bold())
                                        Text("\(svc.host):\(svc.port)").font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button("Connect") {
                                        runManualConnect(host: svc.host, port: svc.port)
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }
                    .padding(6)
                }

                HStack(alignment: .top, spacing: 14) {
                    GroupBox("Pair with 6-Digit Wireless Code") {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Phone IP (e.g. 192.168.1.42)", text: $hostInput)
                            HStack {
                                TextField("Pairing Port", text: $pairingPortInput)
                                TextField("6-Digit Code", text: $pairingCodeInput)
                            }
                            TextField("Connection Port (optional; auto via mDNS)", text: $connectionPortInput)
                            Button("Pair & Connect") {
                                runPairing()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isWorking || hostInput.isEmpty || pairingPortInput.isEmpty || pairingCodeInput.isEmpty)
                        }
                        .textFieldStyle(.roundedBorder)
                        .padding(6)
                    }

                    GroupBox("Manual IP & Connection Port") {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Phone IP (e.g. 192.168.1.42)", text: $manualHost)
                            TextField("Connection Port (default 5555)", text: $manualPort)
                            Text("Use this if already paired or using USB-configured TCP/IP.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer(minLength: 4)
                            Button("Connect Directly") {
                                if let port = Int(manualPort) {
                                    runManualConnect(host: manualHost, port: port)
                                } else {
                                    errorMessage = "Enter a valid numeric port."
                                }
                            }
                            .disabled(isWorking || manualHost.isEmpty || manualPort.isEmpty)
                        }
                        .textFieldStyle(.roundedBorder)
                        .padding(6)
                    }
                }

                if let statusMessage {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if selectedStep > 0 {
                Button("Back") { selectedStep -= 1 }
            }
            Spacer()
            if isWorking {
                ProgressView().scaleEffect(0.8).padding(.trailing, 8)
            }
            if selectedStep < 2 {
                Button("Continue") { selectedStep += 1 }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
    }

    private func statusRow(title: String, detail: String, ok: Bool) -> some View {
        HStack(alignment: .top) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private func stepCard(number: String, title: String, detail: String) -> some View {
        GroupBox {
            HStack(alignment: .top, spacing: 12) {
                Text(number)
                    .font(.headline.bold())
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.accentColor.opacity(0.18)))
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.bold())
                    Text(detail).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(6)
        }
    }

    private func runPairing() {
        guard let pPort = Int(pairingPortInput.trimmingCharacters(in: .whitespaces)) else {
            errorMessage = "Pairing port must be a valid port number."
            return
        }
        let cPort = Int(connectionPortInput.trimmingCharacters(in: .whitespaces))
        isWorking = true
        errorMessage = nil
        statusMessage = "Pairing with \(hostInput):\(pPort)…"

        Task {
            defer { isWorking = false }
            do {
                let device = try await pairingManager.pairAndConnect(
                    host: hostInput,
                    pairingPort: pPort,
                    pairingCode: pairingCodeInput,
                    connectionPort: cPort,
                    discoveredConnectServices: discovery.mdnsConnectServices
                )
                PairedDeviceStore.shared.upsertPairedDevice(device)
                statusMessage = "Paired and connected to \(device.displayName)!"
                onPairedAndReady(device)
                dismiss()
            } catch let err as MirroringError {
                errorMessage = "\(err.title) — \(err.recoverySuggestion)"
                statusMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = nil
            }
        }
    }

    private func runManualConnect(host: String, port: Int) {
        isWorking = true
        errorMessage = nil
        statusMessage = "Connecting to \(host):\(port)…"
        Task {
            defer { isWorking = false }
            do {
                let device = try await pairingManager.connectManual(host: host, port: port)
                PairedDeviceStore.shared.upsertPairedDevice(device)
                statusMessage = "Connected to \(device.displayName)!"
                onPairedAndReady(device)
                dismiss()
            } catch let err as MirroringError {
                errorMessage = "\(err.title) — \(err.recoverySuggestion)"
                statusMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = nil
            }
        }
    }

    private func runEnableWifiFromUSB(_ device: AndroidDevice) {
        isWorking = true
        errorMessage = nil
        statusMessage = "Switching \(device.displayName) to wireless ADB…"
        Task {
            defer { isWorking = false }
            do {
                let wifiDev = try await pairingManager.enableWirelessFromUSB(usbDevice: device)
                PairedDeviceStore.shared.upsertPairedDevice(wifiDev)
                statusMessage = "Wireless ADB ready at \(wifiDev.serial)!"
                onPairedAndReady(wifiDev)
                dismiss()
            } catch let err as MirroringError {
                errorMessage = "\(err.title) — \(err.recoverySuggestion)"
                statusMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = nil
            }
        }
    }
}
