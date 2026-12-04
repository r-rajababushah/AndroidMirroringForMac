import Foundation

public enum AppAppearance: String, Codable, CaseIterable, Sendable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var title: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum MacLockSecurityPolicy: String, Codable, CaseIterable, Sendable {
    case suspendAndRequireAuth = "suspend_auth"
    case disconnectOnLock = "disconnect"
    case stayConnected = "none"

    public var title: String {
        switch self {
        case .suspendAndRequireAuth: return "Suspend Session & Require Mac Auth on Unlock"
        case .disconnectOnLock: return "Disconnect Immediately When Mac Locks"
        case .stayConnected: return "Keep Session Active"
        }
    }
}

public enum KeyboardInputMode: String, Codable, CaseIterable, Sendable {
    case hybrid = "hybrid"
    case textInjection = "text_injection"
    case uhidHardwareKeyboard = "uhid"

    public var title: String {
        switch self {
        case .hybrid: return "Smart Hybrid (Keycodes + Unicode Text)"
        case .textInjection: return "Unicode Text Injection"
        case .uhidHardwareKeyboard: return "Virtual USB Hardware Keyboard (UHID)"
        }
    }
}

public struct ShortcutBinding: Codable, Hashable, Sendable, Identifiable {
    public var id: String { action.rawValue }

    public enum Action: String, Codable, CaseIterable, Sendable {
        case copy = "copy"
        case paste = "paste"
        case cut = "cut"
        case selectAll = "select_all"
        case androidHome = "android_home"
        case androidBack = "android_back"
        case recentApps = "recent_apps"
        case togglePhysicalScreen = "toggle_physical_screen"
        case disconnect = "disconnect"
        case takeScreenshot = "take_screenshot"
        case toggleRecording = "toggle_recording"
        case openAppLauncher = "open_app_launcher"

        public var title: String {
            switch self {
            case .copy: return "Copy"
            case .paste: return "Paste"
            case .cut: return "Cut"
            case .selectAll: return "Select All"
            case .androidHome: return "Android Home"
            case .androidBack: return "Android Back"
            case .recentApps: return "Recent Apps"
            case .togglePhysicalScreen: return "Toggle Physical Phone Display"
            case .disconnect: return "Disconnect"
            case .takeScreenshot: return "Take Screenshot"
            case .toggleRecording: return "Start / Stop Recording"
            case .openAppLauncher: return "Open App Launcher"
            }
        }
    }

    public let action: Action
    public var key: String
    public var command: Bool
    public var option: Bool
    public var shift: Bool
    public var control: Bool

    public init(
        action: Action,
        key: String,
        command: Bool = true,
        option: Bool = false,
        shift: Bool = false,
        control: Bool = false
    ) {
        self.action = action
        self.key = key
        self.command = command
        self.option = option
        self.shift = shift
        self.control = control
    }

    public var displayString: String {
        var parts = ""
        if control { parts += "⌃" }
        if option { parts += "⌥" }
        if shift { parts += "⇧" }
        if command { parts += "⌘" }
        parts += key.uppercased()
        return parts
    }

    public static let defaults: [ShortcutBinding] = [
        ShortcutBinding(action: .copy, key: "c", command: true),
        ShortcutBinding(action: .paste, key: "v", command: true),
        ShortcutBinding(action: .cut, key: "x", command: true),
        ShortcutBinding(action: .selectAll, key: "a", command: true),
        ShortcutBinding(action: .androidHome, key: "h", command: true, option: true),
        ShortcutBinding(action: .androidBack, key: "b", command: true, option: true),
        ShortcutBinding(action: .recentApps, key: "r", command: true, option: true),
        ShortcutBinding(action: .togglePhysicalScreen, key: "p", command: true, option: true),
        ShortcutBinding(action: .disconnect, key: "d", command: true, option: true),
        ShortcutBinding(action: .takeScreenshot, key: "s", command: true, shift: true),
        ShortcutBinding(action: .toggleRecording, key: "r", command: true, shift: true),
        ShortcutBinding(action: .openAppLauncher, key: "k", command: true),
    ]
}

/// Complete persistent application settings covering all 8 Settings tabs.
public struct MirroringSettings: Codable, Equatable, Sendable {
    // General
    public var launchAtLogin: Bool
    public var autoConnectDefaultDevice: Bool
    public var defaultDeviceID: String?
    public var appearance: AppAppearance
    public var alwaysOnTop: Bool
    public var floatingMode: Bool
    public var rememberWindowFrame: Bool
    public var useNativeEmbeddedEngine: Bool

    // Display & Video
    public var performanceProfile: PerformanceProfile
    public var customMaxDimension: Int
    public var customMaxFPS: Int
    public var customBitrateMbps: Double
    public var videoCodec: VideoCodecType
    public var enableHardwareAcceleration: Bool
    public var softwareFallbackEnabled: Bool
    public var turnPhysicalScreenOffOnStart: Bool
    public var keepDeviceAwakeWhilePluggedIn: Bool
    public var disconnectDisplayBehavior: DisplayDisconnectBehavior
    public var enableThermalAdaptiveThrottle: Bool
    public var reduceFPSWhenInactive: Bool

    // Audio
    public var audioForwardingEnabled: Bool
    public var audioCodec: AudioCodecType
    public var audioVolume: Double
    public var audioMuted: Bool
    public var preferredAudioOutputUID: String?

    // Input & Clipboard
    public var keyboardInputMode: KeyboardInputMode
    public var scrollSensitivity: Double
    public var clipboardSyncEnabled: Bool
    public var shortcuts: [ShortcutBinding]

    // File Transfer & Capture
    public var androidTransferDirectory: String
    public var macDownloadDirectoryPath: String
    public var screenshotDirectoryPath: String
    public var recordingDirectoryPath: String
    public var includeAudioInRecordings: Bool
    public var recordingQualityBitrateMbps: Double

    // Notifications
    public var notificationsEnabled: Bool
    public var forwardNotificationsWhenWindowClosed: Bool
    public var hideSensitiveNotificationContent: Bool
    public var mutedNotificationPackages: Set<String>

    // Privacy & Security
    public var macLockPolicy: MacLockSecurityPolicy
    public var requireMacAuthToRevealSensitiveSettings: Bool

    // Favorites
    public var favoriteAppPackages: Set<String>
    public var recentAppPackages: [String]

    public init(isIntelHost: Bool = true) {
        self.launchAtLogin = false
        self.autoConnectDefaultDevice = false
        self.defaultDeviceID = nil
        self.appearance = .system
        self.alwaysOnTop = false
        self.floatingMode = false
        self.rememberWindowFrame = true
        self.useNativeEmbeddedEngine = true

        let defaultProfile = PerformanceProfile.recommendedDefault(isIntel: isIntelHost)
        self.performanceProfile = defaultProfile
        self.customMaxDimension = defaultProfile.maxDimension
        self.customMaxFPS = defaultProfile.maxFPS
        self.customBitrateMbps = Double(defaultProfile.bitrateBps) / 1_000_000.0
        self.videoCodec = .h264
        self.enableHardwareAcceleration = true
        self.softwareFallbackEnabled = true
        self.turnPhysicalScreenOffOnStart = true
        self.keepDeviceAwakeWhilePluggedIn = true
        self.disconnectDisplayBehavior = .restorePrevious
        self.enableThermalAdaptiveThrottle = true
        self.reduceFPSWhenInactive = true

        self.audioForwardingEnabled = true
        self.audioCodec = .aac
        self.audioVolume = 1.0
        self.audioMuted = false
        self.preferredAudioOutputUID = nil

        self.keyboardInputMode = .hybrid
        self.scrollSensitivity = 1.0
        self.clipboardSyncEnabled = true
        self.shortcuts = ShortcutBinding.defaults

        self.androidTransferDirectory = "/sdcard/Download/AndroidMirroring"
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Downloads")
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Desktop")
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Movies")

        self.macDownloadDirectoryPath = downloads + "/AndroidMirroring"
        self.screenshotDirectoryPath = desktop
        self.recordingDirectoryPath = movies + "/AndroidMirroring"
        self.includeAudioInRecordings = true
        self.recordingQualityBitrateMbps = 10.0

        self.notificationsEnabled = true
        self.forwardNotificationsWhenWindowClosed = true
        self.hideSensitiveNotificationContent = true
        self.mutedNotificationPackages = []

        self.macLockPolicy = .suspendAndRequireAuth
        self.requireMacAuthToRevealSensitiveSettings = true

        self.favoriteAppPackages = []
        self.recentAppPackages = []
    }

    public var effectiveMaxDimension: Int {
        performanceProfile == .custom ? customMaxDimension : performanceProfile.maxDimension
    }

    public var effectiveMaxFPS: Int {
        performanceProfile == .custom ? customMaxFPS : performanceProfile.maxFPS
    }

    public var effectiveBitrateBps: Int {
        performanceProfile == .custom
            ? max(1_000_000, Int(customBitrateMbps * 1_000_000.0))
            : performanceProfile.bitrateBps
    }
}

public final class SettingsManager: ObservableObject, @unchecked Sendable {
    public static let shared = SettingsManager()

    private let defaults: UserDefaults
    private let storageKey = "AndroidMirroring.Settings.v1"

    @Published public var settings: MirroringSettings {
        didSet {
            save()
        }
    }

    public init(defaults: UserDefaults = .standard, isIntelHost: Bool = SystemCapabilityProbe.detect().isIntel) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(MirroringSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = MirroringSettings(isIntelHost: isIntelHost)
        }
    }

    public func resetToDefaults(isIntelHost: Bool = SystemCapabilityProbe.detect().isIntel) {
        settings = MirroringSettings(isIntelHost: isIntelHost)
    }

    public func recordAppLaunch(_ packageName: String) {
        settings.recentAppPackages.removeAll { $0 == packageName }
        settings.recentAppPackages.insert(packageName, at: 0)
        if settings.recentAppPackages.count > 12 {
            settings.recentAppPackages = Array(settings.recentAppPackages.prefix(12))
        }
    }

    public func toggleFavoriteApp(_ packageName: String) {
        if settings.favoriteAppPackages.contains(packageName) {
            settings.favoriteAppPackages.remove(packageName)
        } else {
            settings.favoriteAppPackages.insert(packageName)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

/// Persists paired Android devices securely for instant reconnect, renaming, and multi-phone switching.
public final class PairedDeviceStore: ObservableObject, @unchecked Sendable {
    public static let shared = PairedDeviceStore()

    private let defaults: UserDefaults
    private let storageKey = "AndroidMirroring.PairedDevices.v1"

    @Published public private(set) var devices: [AndroidDevice] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([AndroidDevice].self, from: data) {
            self.devices = decoded
        }
    }

    public func upsertPairedDevice(_ device: AndroidDevice) {
        var mutable = device
        mutable.isPaired = true
        if let index = devices.firstIndex(where: { $0.id == mutable.id || $0.serial == mutable.serial }) {
            let existingCustomName = devices[index].customName
            if mutable.customName == nil {
                mutable.customName = existingCustomName
            }
            devices[index] = mutable
        } else {
            devices.append(mutable)
        }
        save()
    }

    public func renameDevice(id: String, newName: String?) {
        guard let index = devices.firstIndex(where: { $0.id == id || $0.serial == id }) else { return }
        let trimmed = newName?.trimmingCharacters(in: .whitespacesAndNewlines)
        devices[index].customName = (trimmed?.isEmpty ?? true) ? nil : trimmed
        save()
    }

    public func removeDevice(id: String) {
        devices.removeAll { $0.id == id || $0.serial == id }
        save()
    }

    public func clearAll() {
        devices.removeAll()
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
