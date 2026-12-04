import ADBKit
import AppKit
import MirroringCore
import SwiftUI

public struct AppLauncherView: View {
    @ObservedObject var session: SessionManager
    @State private var searchText = ""
    @State private var showSystemApps = false

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("Search Android apps…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.title3)
                Toggle("System", isOn: $showSystemApps)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Button {
                    Task { await session.loadLaunchableApps() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload installed Android apps")
            }
            .padding(14)
            .background(.ultraThinMaterial)

            Divider()

            if session.isLoadingApps {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading Android applications…").font(.caption).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !favoriteApps.isEmpty && searchText.isEmpty {
                            sectionGrid(title: "Favorites", apps: favoriteApps)
                        }
                        if !recentApps.isEmpty && searchText.isEmpty {
                            sectionGrid(title: "Recently Opened", apps: recentApps)
                        }
                        sectionGrid(title: searchText.isEmpty ? "All Applications" : "Search Results", apps: filteredApps)
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 540, height: 460)
        .onAppear {
            if session.launchableApps.isEmpty {
                Task { await session.loadLaunchableApps() }
            }
        }
    }

    private var filteredApps: [AndroidAppEntry] {
        session.launchableApps.filter { app in
            if !showSystemApps && app.isSystem && searchText.isEmpty {
                return false
            }
            if searchText.isEmpty { return true }
            return app.appName.localizedCaseInsensitiveContains(searchText)
                || app.packageName.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var favoriteApps: [AndroidAppEntry] {
        let favs = session.settingsManager.settings.favoriteAppPackages
        return session.launchableApps.filter { favs.contains($0.packageName) }
    }

    private var recentApps: [AndroidAppEntry] {
        let recents = session.settingsManager.settings.recentAppPackages
        return recents.compactMap { pkg in session.launchableApps.first(where: { $0.packageName == pkg }) }
    }

    private func sectionGrid(title: String, apps: [AndroidAppEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.bold()).foregroundColor(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(apps) { app in
                    HStack(spacing: 8) {
                        Group {
                            if let data = app.iconPNGData, let nsImg = NSImage(data: data) {
                                Image(nsImage: nsImg).resizable().frame(width: 24, height: 24).cornerRadius(6)
                            } else {
                                Image(systemName: "app.fill").font(.title3).foregroundColor(.accentColor)
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.appName).font(.subheadline).lineLimit(1)
                            Text(app.packageName).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button {
                            session.settingsManager.toggleFavoriteApp(app.packageName)
                        } label: {
                            Image(systemName: session.settingsManager.settings.favoriteAppPackages.contains(app.packageName) ? "star.fill" : "star")
                                .font(.caption)
                                .foregroundColor(.yellow)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        session.launchAndroidApp(app.packageName)
                    }
                }
            }
        }
    }
}

public struct DeviceDashboardView: View {
    @ObservedObject var session: SessionManager

    private var device: AndroidDevice? { session.connectionManager.activeDevice }
    private var stats: SessionStats { session.stats }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "iphone.gen3")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading) {
                    Text(device?.displayName ?? "No Active Device").font(.headline)
                    Text("\(device?.manufacturer ?? "—") \(device?.model ?? "") · Android \(device?.androidVersion ?? "—")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                metricRow("Physical Display", stats.physicalDisplayState.rawValue)
                metricRow("Battery", stats.batteryPercent.map { "\($0)%\(stats.isCharging == true ? " (Charging)" : "")" } ?? "—")
                metricRow("Connection", "\(device?.transport.rawValue ?? "—") · \(stats.connectionQuality.rawValue)")
                if let rtt = stats.roundTripLatencyMs {
                    metricRow("ADB Ping RTT", String(format: "%.1f ms", rtt))
                }
                metricRow("Resolution", stats.resolutionString)
                metricRow("Frame Rate", stats.measuredFPS > 0 ? String(format: "%.1f FPS", stats.measuredFPS) : "—")
                metricRow("Video Codec", stats.videoCodec.rawValue.uppercased())
                metricRow("Bitrate", stats.estimatedBitrateMbps > 0 ? String(format: "%.2f Mbps", stats.estimatedBitrateMbps) : "—")
                metricRow("Decoder", stats.decoderName)
                if let lat = stats.lastFrameLatencyMs {
                    metricRow("Decode Latency", String(format: "%.2f ms", lat))
                }
                metricRow("Audio", stats.audioEnabled ? (stats.audioCodec?.rawValue.uppercased() ?? "Active") : (stats.audioUnavailableReason ?? "Disabled"))
                metricRow("Dropped Frames", "\(stats.droppedFrames)")
            }
            .font(.caption)
        }
        .padding(14)
        .frame(width: 330)
    }

    private func metricRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundColor(.secondary)
            Spacer(minLength: 10)
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
    }
}

public struct FileTransferSheetView: View {
    @ObservedObject var session: SessionManager
    @ObservedObject var transferManager: FileTransferManager
    @State private var remotePath = "/sdcard/Download"
    @State private var remoteEntries: [RemoteFileEntry] = []
    @State private var isLoadingRemote = false
    @State private var remoteError: String?

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("File Sharing (Mac ↔ Android)")
                    .font(.headline)
                Spacer()
                Button("Send Files from Mac…") {
                    chooseFilesToSend()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
            .background(.ultraThinMaterial)

            Divider()

            HSplitView {
                // Left: Android Remote Browser (Android -> Mac)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Phone Storage").font(.subheadline.bold())
                        Spacer()
                        TextField("Path", text: $remotePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Button("Go") { Task { await refreshRemoteDir() } }
                    }
                    if isLoadingRemote {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let remoteError {
                        Text(remoteError).font(.caption).foregroundColor(.red).padding()
                        Spacer()
                    } else {
                        List(remoteEntries) { entry in
                            HStack {
                                Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                                    .foregroundColor(entry.isDirectory ? .blue : .secondary)
                                Text(entry.name).font(.caption).lineLimit(1)
                                Spacer()
                                if entry.isDirectory {
                                    Button("Open") {
                                        remotePath = entry.fullPath
                                        Task { await refreshRemoteDir() }
                                    }
                                    .font(.caption2)
                                }
                                Button("Pull to Mac") {
                                    pullEntry(entry)
                                }
                                .font(.caption2)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(minWidth: 280)

                // Right: Transfer Queue
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Transfers (\(transferManager.items.count))").font(.subheadline.bold())
                        Spacer()
                        Button("Clear Completed") { transferManager.clearCompleted() }
                            .font(.caption)
                    }
                    List(transferManager.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.fileName).font(.caption.bold())
                                Spacer()
                                Text(item.direction.rawValue).font(.caption2).foregroundColor(.secondary)
                            }
                            ProgressView(value: item.progress)
                            HStack {
                                Text(statusLabel(item))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                if item.sha256Verified == true {
                                    Label("SHA-256 Verified", systemImage: "checkmark.shield.fill")
                                        .font(.caption2)
                                        .foregroundColor(.green)
                                }
                                if !item.status.isTerminal {
                                    Button("Cancel") { transferManager.cancelTransfer(id: item.id) }.font(.caption2)
                                } else if case .failed = item.status, let serial = session.connectionManager.activeDevice?.serial {
                                    Button("Retry") { transferManager.retryTransfer(id: item.id, serial: serial) }.font(.caption2)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(10)
                .frame(minWidth: 320)
            }
        }
        .frame(width: 700, height: 440)
        .onAppear {
            Task { await refreshRemoteDir() }
        }
    }

    private func chooseFilesToSend() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            session.handleDroppedFiles(panel.urls)
        }
    }

    private func pullEntry(_ entry: RemoteFileEntry) {
        guard let serial = session.connectionManager.activeDevice?.serial else { return }
        let destDir = URL(fileURLWithPath: session.settingsManager.settings.macDownloadDirectoryPath, isDirectory: true)
        transferManager.enqueueDownload(remotePath: entry.fullPath, isDirectory: entry.isDirectory, serial: serial, localDirectoryURL: destDir)
    }

    private func refreshRemoteDir() async {
        guard let serial = session.connectionManager.activeDevice?.serial else {
            remoteError = "Connect a device to browse Android storage."
            return
        }
        isLoadingRemote = true
        remoteError = nil
        defer { isLoadingRemote = false }
        do {
            remoteEntries = try await transferManager.listAndroidDirectory(serial: serial, directoryPath: remotePath)
        } catch {
            remoteError = error.localizedDescription
        }
    }

    private func statusLabel(_ item: FileTransferItem) -> String {
        switch item.status {
        case .queued: return "Queued"
        case .transferring: return "Transferring…"
        case .verifying: return "Verifying SHA-256…"
        case .completed:
            let mbps = item.bytesPerSecond / 1_048_576.0
            return String(format: "Done (%.1f MB/s) → %@", mbps, item.destinationPath)
        case .cancelled: return "Cancelled"
        case .failed(let msg): return "Failed: \(msg)"
        }
    }
}
