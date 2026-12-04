import Foundation

/// Represents how an Android device is currently reachable via ADB.
public enum DeviceTransport: String, Codable, Sendable, CaseIterable {
    case usb = "USB"
    case wifi = "Wi-Fi"
    case hotspot = "Hotspot"
    case unknown = "Unknown"
}

/// High-level ADB authorization & connection state.
public enum ADBDeviceState: String, Codable, Sendable {
    case device = "device"
    case unauthorized = "unauthorized"
    case offline = "offline"
    case recovery = "recovery"
    case sideload = "sideload"
    case disconnected = "disconnected"
    case unknown = "unknown"

    public var isAuthorizedAndOnline: Bool {
        self == .device
    }
}

/// Explicit distinction between the 4 physical Android display/device states required by Section 6.
public enum PhysicalDisplayState: String, Codable, Sendable {
    case physicalScreenOn = "Physical Screen On"
    case physicalScreenOffMirroring = "Physical Screen Off (Active Mirroring)"
    case secureLockScreen = "Android Secure Lock Screen"
    case deviceSleeping = "Android Sleeping"
    case devicePoweredOff = "Android Powered Off / Disconnected"
    case unknown = "Unknown"
}

/// Represents a discovered or paired Android smartphone.
public struct AndroidDevice: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var serial: String
    public var customName: String?
    public var model: String
    public var manufacturer: String
    public var marketName: String?
    public var androidVersion: String
    public var sdkInt: Int
    public var transport: DeviceTransport
    public var adbState: ADBDeviceState
    public var ipAddress: String?
    public var connectionPort: Int?
    public var hotspotGatewayIP: String?
    public var lastHotspotPort: Int?
    public var mdnsServiceName: String?
    public var isPaired: Bool
    public var lastSeenAt: Date
    public var lastConnectedAt: Date?
    public var companionAvailable: Bool

    public init(
        id: String? = nil,
        serial: String,
        customName: String? = nil,
        model: String = "Android Device",
        manufacturer: String = "",
        marketName: String? = nil,
        androidVersion: String = "",
        sdkInt: Int = 0,
        transport: DeviceTransport = .unknown,
        adbState: ADBDeviceState = .unknown,
        ipAddress: String? = nil,
        connectionPort: Int? = nil,
        hotspotGatewayIP: String? = nil,
        lastHotspotPort: Int? = nil,
        mdnsServiceName: String? = nil,
        isPaired: Bool = false,
        lastSeenAt: Date = Date(),
        lastConnectedAt: Date? = nil,
        companionAvailable: Bool = false
    ) {
        self.id = id ?? serial
        self.serial = serial
        self.customName = customName
        self.model = model
        self.manufacturer = manufacturer
        self.marketName = marketName
        self.androidVersion = androidVersion
        self.sdkInt = sdkInt
        self.transport = transport
        self.adbState = adbState
        self.ipAddress = ipAddress
        self.connectionPort = connectionPort
        self.hotspotGatewayIP = hotspotGatewayIP
        self.lastHotspotPort = lastHotspotPort
        self.mdnsServiceName = mdnsServiceName
        self.isPaired = isPaired
        self.lastSeenAt = lastSeenAt
        self.lastConnectedAt = lastConnectedAt
        self.companionAvailable = companionAvailable
    }

    public var displayName: String {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customName
        }
        if let marketName, !marketName.isEmpty {
            return marketName
        }
        if !manufacturer.isEmpty && !model.isEmpty {
            if model.lowercased().hasPrefix(manufacturer.lowercased()) {
                return model
            }
            return "\(manufacturer) \(model)"
        }
        return model.isEmpty ? serial : model
    }

    public var supportsWirelessDebugging: Bool {
        sdkInt == 0 || sdkInt >= 30 // Android 11 (API 30)+
    }

    public var supportsAudioForwarding: Bool {
        sdkInt == 0 || sdkInt >= 30 // Android 11 (API 30)+
    }
}

/// Discovered mDNS ADB endpoint before or during connection/pairing.
public struct DiscoveredMDNSService: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, Codable {
        case tlsConnect = "_adb-tls-connect._tcp"
        case tlsPairing = "_adb-tls-pairing._tcp"
        case tcpLegacy = "_adb._tcp"
    }

    public var id: String { "\(kind.rawValue):\(serviceName):\(host):\(port)" }
    public let serviceName: String
    public let kind: Kind
    public let host: String
    public let port: Int
    public let discoveredAt: Date

    public init(serviceName: String, kind: Kind, host: String, port: Int, discoveredAt: Date = Date()) {
        self.serviceName = serviceName
        self.kind = kind
        self.host = host
        self.port = port
        self.discoveredAt = discoveredAt
    }
}
