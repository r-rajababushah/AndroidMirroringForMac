import ADBKit
import AppKit
import MirroringCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var sessionManager: SessionManager?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard let session = sessionManager else { return }
        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await session.disconnect()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 2.0)
    }
}

@main
struct AndroidMirroringApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = SessionManager()
    @StateObject private var settingsManager = SettingsManager.shared

    var body: some Scene {
        WindowGroup("Android Mirroring") {
            MirroringWindowView(session: session)
                .preferredColorScheme(colorSchemeFor(session.settingsManager.settings.appearance))
                .onAppear {
                    appDelegate.sessionManager = session
                    session.startup()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Pair Android Device…") {
                    session.showOnboardingSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Disconnect") {
                    Task { await session.disconnect() }
                }
                .keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(!session.runState.isMirroring)
            }

            CommandMenu("Device") {
                Button("Android Home") { session.sendHome() }
                    .keyboardShortcut("h", modifiers: [.command, .option])
                    .disabled(!session.runState.isMirroring)

                Button("Android Back") { session.sendBack() }
                    .keyboardShortcut("b", modifiers: [.command, .option])
                    .disabled(!session.runState.isMirroring)

                Button("Recent Apps") { session.sendRecentApps() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(!session.runState.isMirroring)

                Divider()

                Button("Toggle Physical Phone Display") { session.togglePhysicalDisplay() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .disabled(!session.runState.isMirroring)

                Button("Open App Launcher…") {
                    session.showAppLauncher.toggle()
                    Task { await session.loadLaunchableApps() }
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(!session.runState.isMirroring)

                Button("File Sharing…") { session.showFileTransferSheet.toggle() }
                    .disabled(!session.runState.isMirroring)

                Divider()

                Button("Take Screenshot") { session.takeScreenshot() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!session.runState.isMirroring)

                Button(session.isRecording ? "Stop Screen Recording" : "Start Screen Recording") {
                    session.toggleScreenRecording()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!session.runState.isMirroring)

                Divider()

                Button("Open Notification Shade") { session.expandNotificationShade() }
                    .disabled(!session.runState.isMirroring)
                Button("Open Quick Settings") { session.expandQuickSettings() }
                    .disabled(!session.runState.isMirroring)
                Button("Rotate Orientation") { session.rotateDevice() }
                    .disabled(!session.runState.isMirroring)
            }

            CommandMenu("View") {
                Toggle("Always on Top", isOn: $settingsManager.settings.alwaysOnTop)
                Toggle("Floating Window Mode", isOn: $settingsManager.settings.floatingMode)
            }
        }

        Settings {
            SettingsView(session: session)
                .preferredColorScheme(colorSchemeFor(session.settingsManager.settings.appearance))
        }
    }

    private func colorSchemeFor(_ appearance: AppAppearance) -> ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
