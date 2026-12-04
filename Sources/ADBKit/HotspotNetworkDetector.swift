import Foundation
import MirroringCore

public struct HotspotCandidate: Equatable, Sendable {
    public let gatewayIP: String
    public let interfaceName: String
    public let localIP: String?
    public let gatewayMAC: String?
    public let isLikelyPhoneHotspot: Bool

    public init(
        gatewayIP: String,
        interfaceName: String,
        localIP: String? = nil,
        gatewayMAC: String? = nil,
        isLikelyPhoneHotspot: Bool = false
    ) {
        self.gatewayIP = gatewayIP
        self.interfaceName = interfaceName
        self.localIP = localIP
        self.gatewayMAC = gatewayMAC
        self.isLikelyPhoneHotspot = isLikelyPhoneHotspot
    }
}

public struct AndroidNetworkInterfaceAddress: Equatable, Sendable {
    public let interfaceName: String
    public let ipv4Address: String

    public init(interfaceName: String, ipv4Address: String) {
        self.interfaceName = interfaceName
        self.ipv4Address = ipv4Address
    }

    public var isHotspotOrTetherInterface: Bool {
        let lower = interfaceName.lowercased()
        return lower.hasPrefix("ap")
            || lower.hasPrefix("swlan")
            || lower.hasPrefix("softap")
            || lower.hasPrefix("wlan1")
            || lower.hasPrefix("wlan2")
            || lower.hasPrefix("rndis")
            || lower.hasPrefix("usb")
            || lower.hasPrefix("bridge")
            || lower.hasPrefix("bt-pan")
    }
}

/// Detects Mac default gateway IPs (including Android Wi-Fi hotspots & USB/Bluetooth tethering)
/// and resolves Android's matching SoftAP / tethering interface IP.
public enum HotspotNetworkDetector {
    public static func detectCurrentCandidate() async -> HotspotCandidate? {
        let res = try? await ADBProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/netstat"),
            arguments: ["-rn", "-f", "inet"],
            timeoutSeconds: 4.0
        )
        guard let output = res?.stdout, !output.isEmpty else {
            return nil
        }
        return parseMacRoutingTable(output, localInterfaces: localIPv4ByInterface())
    }

    /// Parses `/usr/sbin/netstat -rn -f inet` output to extract the active default gateway IP, interface, and hotspot likelihood.
    public static func parseMacRoutingTable(
        _ output: String,
        localInterfaces: [String: String] = [:]
    ) -> HotspotCandidate? {
        var defaultGateway: String?
        var defaultInterface: String?
        var gatewayMACs: [String: String] = [:]

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard cols.count >= 4 else { continue }

            let destination = cols[0]
            let gateway = cols[1]
            let netif = cols[3]

            if destination == "default", defaultGateway == nil, isValidIPv4(gateway) {
                defaultGateway = gateway
                defaultInterface = netif
            } else if isValidIPv4(destination), isMacAddress(gateway) {
                gatewayMACs[destination] = gateway
            }
        }

        guard let gw = defaultGateway, let iface = defaultInterface else {
            return nil
        }

        let mac = gatewayMACs[gw]
        let likely = isLikelyAndroidHotspot(gatewayIP: gw, macAddress: mac, interfaceName: iface)
        return HotspotCandidate(
            gatewayIP: gw,
            interfaceName: iface,
            localIP: localInterfaces[iface],
            gatewayMAC: mac,
            isLikelyPhoneHotspot: likely
        )
    }

    /// Parses `adb shell ip -4 -o addr show` output across Wi-Fi, SoftAP (`ap0`/`swlan0`/`wlan1`), and USB tether (`rndis0`).
    public static func parseAndroidIPv4Interfaces(_ output: String) -> [AndroidNetworkInterfaceAddress] {
        var results: [AndroidNetworkInterfaceAddress] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 4,
                  let inetIndex = tokens.firstIndex(of: "inet"),
                  inetIndex + 1 < tokens.count else {
                continue
            }
            let iface = tokens[1].trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            let lower = iface.lowercased()
            // Skip loopback & cellular carrier data interfaces (rmnet/v4-rmnet/ccmni/pdp)
            if lower == "lo" || lower.contains("rmnet") || lower.hasPrefix("ccmni") || lower.hasPrefix("dummy") {
                continue
            }
            let ipWithMask = tokens[inetIndex + 1]
            let ip = ipWithMask.split(separator: "/").first.map(String.init) ?? ""
            if isValidIPv4(ip) {
                results.append(AndroidNetworkInterfaceAddress(interfaceName: iface, ipv4Address: ip))
            }
        }
        return results
    }

    /// Selects the best Android IPv4 reachable from the Mac, prioritizing matching subnet/gateway for hotspot setups.
    public static func selectBestReachableIP(
        from interfaces: [AndroidNetworkInterfaceAddress],
        macHotspotGatewayIP: String?
    ) -> (ip: String, isHotspot: Bool)? {
        if let gw = macHotspotGatewayIP,
           let exactMatch = interfaces.first(where: { $0.ipv4Address == gw }) {
            return (exactMatch.ipv4Address, true)
        }
        if let gw = macHotspotGatewayIP,
           let subnetMatch = interfaces.first(where: { same24Subnet($0.ipv4Address, gw) }) {
            return (subnetMatch.ipv4Address, subnetMatch.isHotspotOrTetherInterface)
        }
        if let hotspotIface = interfaces.first(where: { $0.isHotspotOrTetherInterface }) {
            return (hotspotIface.ipv4Address, true)
        }
        if let wlan = interfaces.first(where: { $0.interfaceName.lowercased().hasPrefix("wlan") }) {
            return (wlan.ipv4Address, false)
        }
        return interfaces.first.map { ($0.ipv4Address, $0.isHotspotOrTetherInterface) }
    }

    public static func isLikelyAndroidHotspot(gatewayIP: String, macAddress: String?, interfaceName: String) -> Bool {
        // Common Android AOSP / OEM hotspot & USB tethering ranges
        if gatewayIP.hasPrefix("192.168.43.") || gatewayIP.hasPrefix("192.168.42.") || gatewayIP.hasPrefix("192.168.44.") {
            return true
        }
        // Locally administered MAC address (bit 1 of first octet set, e.g. x2, x6, xA, xE) is typical for phone hotspots
        if let mac = macAddress, let firstOctetHex = mac.split(separator: ":").first,
           let firstByte = UInt8(firstOctetHex, radix: 16), (firstByte & 0x02) != 0 {
            return true
        }
        // Carrier-shared private /24 /16 hotspot ranges (Android 12+ randomized SoftAP subnets like 172.26.x.x or 10.x.x.x)
        if gatewayIP.hasPrefix("172.") {
            let parts = gatewayIP.split(separator: ".")
            if parts.count == 4, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        if interfaceName.hasPrefix("bridge") {
            return true
        }
        return false
    }

    private static func localIPv4ByInterface() -> [String: String] {
        var map: [String: String] = [:]
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return map }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var sinAddr = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sinAddr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    map[name] = String(cString: buf)
                }
            }
            ptr = current.pointee.ifa_next
        }
        return map
    }

    private static func same24Subnet(_ a: String, _ b: String) -> Bool {
        let pA = a.split(separator: ".")
        let pB = b.split(separator: ".")
        guard pA.count == 4, pB.count == 4 else { return false }
        return pA[0] == pB[0] && pA[1] == pB[1] && pA[2] == pB[2]
    }

    private static func isValidIPv4(_ str: String) -> Bool {
        let parts = str.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
    }

    private static func isMacAddress(_ str: String) -> Bool {
        let parts = str.split(separator: ":")
        return parts.count == 6 && parts.allSatisfy { $0.count <= 2 && UInt8($0, radix: 16) != nil }
    }
}
