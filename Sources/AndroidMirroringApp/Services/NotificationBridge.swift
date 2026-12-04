import CompanionBridge
import Foundation
import MirroringCore
import UserNotifications

/// Bridges authenticated Android Companion notifications to macOS Notification Center (`UNUserNotificationCenter`)
/// while enforcing per-app filters, sensitive OTP redaction, and safe click/dismissal synchronization.
@MainActor
public final class NotificationBridge: NSObject, ObservableObject {
    @Published public private(set) var recentNotifications: [AndroidNotificationItem] = []
    @Published public private(set) var isCompanionConnected = false
    @Published public private(set) var lastTelemetry: CompanionTelemetry?
    @Published public var companionAppsWithIcons: [AndroidAppEntry] = []

    public let client: CompanionClient
    private let settingsManager: SettingsManager
    private var isWindowOpen = true

    public var onOpenAppFromNotification: ((String) -> Void)?

    public init(
        settingsManager: SettingsManager = .shared,
        client: CompanionClient = CompanionClient()
    ) {
        self.settingsManager = settingsManager
        self.client = client
        super.init()
        self.client.delegate = self
        configureUserNotificationCenterIfBundled()
    }

    public func setMirroringWindowOpen(_ open: Bool) {
        isWindowOpen = open
    }

    public func requestSystemNotificationPermission() {
        guard Self.canUseUserNotificationCenter else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    public func connect(device: AndroidDevice, pairingTokenHex: String) async throws {
        requestSystemNotificationPermission()
        try await client.connect(device: device, pairingTokenHex: pairingTokenHex)
        isCompanionConnected = true
    }

    public func connectWithSavedKeychainSecret(device: AndroidDevice) async -> Bool {
        guard let data = try? await KeychainManager.shared.loadSecret(forAccount: "companion.\(device.id)"),
              let tokenHex = String(data: data, encoding: .utf8),
              tokenHex.count == 64 else {
            return false
        }
        do {
            try await connect(device: device, pairingTokenHex: tokenHex)
            return true
        } catch {
            return false
        }
    }

    public func disconnect() async {
        await client.disconnect()
        isCompanionConnected = false
    }

    public func dismissNotification(id: String) {
        recentNotifications.removeAll { $0.id == id }
        client.dismissNotification(id: id)
        if Self.canUseUserNotificationCenter {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        }
    }

    private func configureUserNotificationCenterIfBundled() {
        guard Self.canUseUserNotificationCenter else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    private static var canUseUserNotificationCenter: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private func deliverNotificationToMac(_ item: AndroidNotificationItem) {
        let settings = settingsManager.settings
        guard settings.notificationsEnabled else { return }
        guard !settings.mutedNotificationPackages.contains(item.packageName) else { return }
        if !isWindowOpen && !settings.forwardNotificationsWhenWindowClosed {
            return
        }

        recentNotifications.removeAll { $0.id == item.id }
        recentNotifications.insert(item, at: 0)
        if recentNotifications.count > 40 {
            recentNotifications = Array(recentNotifications.prefix(40))
        }

        guard Self.canUseUserNotificationCenter else { return }
        let content = UNMutableNotificationContent()
        content.title = item.appName
        content.subtitle = item.title
        content.body = (settings.hideSensitiveNotificationContent && item.isSensitiveRedacted)
            ? "Sensitive notification content hidden"
            : item.text
        content.sound = .default
        content.userInfo = [
            "packageName": item.packageName,
            "notificationId": item.id,
        ]

        // Attach app icon if available
        if let iconData = item.iconPNGData {
            let iconURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("am-notif-\(UUID().uuidString).png")
            if (try? iconData.write(to: iconURL)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "app-icon", url: iconURL) {
                content.attachments = [attachment]
            }
        }

        let request = UNNotificationRequest(identifier: item.id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

extension NotificationBridge: CompanionClientDelegate {
    nonisolated public func companionClient(_ client: CompanionClient, didReceiveNotification item: AndroidNotificationItem) {
        Task { @MainActor [weak self] in
            self?.deliverNotificationToMac(item)
        }
    }

    nonisolated public func companionClient(_ client: CompanionClient, didRemoveNotification id: String) {
        Task { @MainActor [weak self] in
            self?.recentNotifications.removeAll { $0.id == id }
            if Self.canUseUserNotificationCenter {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
            }
        }
    }

    nonisolated public func companionClient(_ client: CompanionClient, didReceiveApps apps: [AndroidAppEntry]) {
        Task { @MainActor [weak self] in
            self?.companionAppsWithIcons = apps
        }
    }

    nonisolated public func companionClient(_ client: CompanionClient, didReceiveTelemetry telemetry: CompanionTelemetry) {
        Task { @MainActor [weak self] in
            self?.lastTelemetry = telemetry
        }
    }

    nonisolated public func companionClient(_ client: CompanionClient, didDisconnect error: MirroringError?) {
        Task { @MainActor [weak self] in
            self?.isCompanionConnected = false
        }
    }
}

extension NotificationBridge: UNUserNotificationCenterDelegate {
    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let pkg = userInfo["packageName"] as? String
        let notifId = userInfo["notificationId"] as? String
        let isDismiss = (response.actionIdentifier == UNNotificationDismissActionIdentifier)
        Task { @MainActor [weak self] in
            if isDismiss, let notifId {
                self?.dismissNotification(id: notifId)
            } else if let pkg {
                self?.onOpenAppFromNotification?(pkg)
                self?.client.openApp(packageName: pkg)
            }
        }
        completionHandler()
    }
}
