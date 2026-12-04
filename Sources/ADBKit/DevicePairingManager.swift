import Foundation
import MirroringCore

/// Coordinates Android 11+ wireless code pairing, manual IP:port pairing, USB-to-Wi-Fi transition,
/// and multi-device persistence.
public actor DevicePairingManager {
    private let adb: ADBManager
    private let diagnostics: DiagnosticsManager

    public init(adb: ADBManager = .shared, diagnostics: DiagnosticsManager = .shared) {
        self.adb = adb
        self.diagnostics = diagnostics
    }

    /// Pairs using Android 11+ Wireless Debugging 6-digit code and connects to either an explicit connection port
    /// or the automatically discovered `_adb-tls-connect._tcp` port for the same host.
    public func pairAndConnect(
        host: String,
        pairingPort: Int,
        pairingCode: String,
        connectionPort: Int?,
        discoveredConnectServices: [DiscoveredMDNSService]
    ) async throws -> AndroidDevice {
        _ = try await adb.pair(host: host, port: pairingPort, pairingCode: pairingCode)

        // Allow Android mDNS daemon a brief moment to advertise _adb-tls-connect._tcp after pairing.
        var targetPort = connectionPort
        if targetPort == nil {
            if let match = discoveredConnectServices.first(where: { $0.host == host }) {
                targetPort = match.port
            } else {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let mdnsNow = (try? await adb.listMDNSServices()) ?? []
                targetPort = mdnsNow.first(where: { $0.kind == .tlsConnect && $0.host == host })?.port
            }
        }

        guard let resolvedPort = targetPort else {
            throw MirroringError.connectionTimeout(
                endpoint: "\(host) (paired successfully, enter the Wireless Debugging connection port)"
            )
        }

        return try await connectManual(host: host, port: resolvedPort)
    }

    /// Connects to an already-paired wireless ADB endpoint (`ip:port`), optionally tagging it as a Phone Hotspot transport.
    public func connectManual(host: String, port: Int, isHotspot: Bool = false) async throws -> AndroidDevice {
        let (cleanHost, cleanPort) = try PathValidator.validateHostAndPort(host: host, port: port)
        do {
            _ = try await adb.connect(host: cleanHost, port: cleanPort)
        } catch let mErr as MirroringError {
            if case .localNetworkPermissionDenied = mErr {
                throw mErr
            }
            if isHotspot {
                throw MirroringError.hotspotADBNotEnabled(gatewayIP: cleanHost)
            }
            throw mErr
        } catch {
            if isHotspot {
                throw MirroringError.hotspotADBNotEnabled(gatewayIP: cleanHost)
            }
            throw error
        }

        let expectedSerial = "\(cleanHost):\(cleanPort)"
        let devices = try await adb.listDevices()
        guard let matched = devices.first(where: {
            $0.serial == expectedSerial || ($0.ipAddress == cleanHost && $0.connectionPort == cleanPort)
        }) ?? devices.first(where: { ($0.transport == .wifi || $0.transport == .hotspot) && $0.ipAddress == cleanHost }) else {
            if isHotspot {
                throw MirroringError.hotspotADBNotEnabled(gatewayIP: cleanHost)
            }
            throw MirroringError.deviceNotFound(serial: expectedSerial)
        }

        if matched.adbState == .unauthorized {
            throw MirroringError.unauthorizedDevice(serial: matched.serial)
        }
        guard matched.adbState.isAuthorizedAndOnline else {
            throw isHotspot
                ? MirroringError.hotspotADBNotEnabled(gatewayIP: cleanHost)
                : MirroringError.deviceNotFound(serial: matched.serial)
        }

        var enriched = try await adb.enrichDeviceDetails(matched)
        enriched.transport = isHotspot ? .hotspot : .wifi
        enriched.ipAddress = enriched.ipAddress ?? cleanHost
        enriched.connectionPort = enriched.connectionPort ?? cleanPort
        if isHotspot {
            enriched.hotspotGatewayIP = cleanHost
            enriched.lastHotspotPort = cleanPort
        }
        enriched.isPaired = true
        enriched.lastConnectedAt = Date()
        return enriched
    }

    /// Connects directly to an Android smartphone acting as the Mac's Wi-Fi / USB Personal Hotspot.
    public func connectViaHotspot(gatewayIP: String, port: Int = 5555) async throws -> AndroidDevice {
        await diagnostics.log(.info, category: "Pairing", "Connecting via Phone Hotspot gateway \(gatewayIP):\(port)")
        return try await connectManual(host: gatewayIP, port: port, isHotspot: true)
    }

    /// Transitions an authorized USB-connected phone to wireless ADB over TCP/IP port 5555 (works for both Wi-Fi LAN and Phone Hotspot).
    public func enableWirelessFromUSB(
        usbDevice: AndroidDevice,
        tcpipPort: Int = 5555,
        macHotspotGatewayIP: String? = nil
    ) async throws -> AndroidDevice {
        guard usbDevice.adbState.isAuthorizedAndOnline else {
            throw usbDevice.adbState == .unauthorized
                ? MirroringError.unauthorizedDevice(serial: usbDevice.serial)
                : MirroringError.deviceNotFound(serial: usbDevice.serial)
        }
        let detectedGateway: String?
        if let macHotspotGatewayIP {
            detectedGateway = macHotspotGatewayIP
        } else {
            detectedGateway = (await HotspotNetworkDetector.detectCurrentCandidate())?.gatewayIP
        }

        guard let reachable = try await adb.queryBestReachableIPv4(serial: usbDevice.serial, macHotspotGatewayIP: detectedGateway) else {
            // If Android didn't list an interface matching yet, check if Mac is directly on hotspot gateway
            if let gw = detectedGateway {
                try await adb.enableTCPIP(serial: usbDevice.serial, port: tcpipPort)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                var hotspotDev = try await connectManual(host: gw, port: tcpipPort, isHotspot: true)
                hotspotDev.customName = usbDevice.customName
                return hotspotDev
            }
            throw MirroringError.wifiInterrupted
        }

        try await adb.enableTCPIP(serial: usbDevice.serial, port: tcpipPort)
        try? await Task.sleep(nanoseconds: 1_200_000_000)

        let useHotspot = reachable.isHotspot || (reachable.ip == detectedGateway)
        var wirelessDevice = try await connectManual(host: reachable.ip, port: tcpipPort, isHotspot: useHotspot)
        wirelessDevice.customName = usbDevice.customName
        await diagnostics.log(
            .info,
            category: "Pairing",
            "Transitioned USB device \(usbDevice.serial) to \(useHotspot ? "Phone Hotspot" : "Wi-Fi") \(reachable.ip):\(tcpipPort)"
        )
        return wirelessDevice
    }

    /// Attempts to reconnect a previously paired device across USB, mDNS, current Phone Hotspot gateway, or saved LAN IP.
    public func reconnectSavedDevice(
        _ saved: AndroidDevice,
        attachedDevices: [AndroidDevice],
        mdnsServices: [DiscoveredMDNSService],
        currentHotspotGatewayIP: String? = nil
    ) async throws -> AndroidDevice {
        // 1. Prefer live USB if currently plugged in
        if let usb = attachedDevices.first(where: {
            $0.transport == .usb && $0.adbState.isAuthorizedAndOnline &&
            ($0.serial == saved.serial || (!$0.model.isEmpty && $0.model == saved.model))
        }) {
            return try await adb.enrichDeviceDetails(usb)
        }

        // 2. Check already-attached Wi-Fi or Hotspot ADB device
        if let liveWifi = attachedDevices.first(where: {
            $0.adbState.isAuthorizedAndOnline &&
            ($0.serial == saved.serial ||
             ($0.ipAddress != nil && ($0.ipAddress == saved.ipAddress || $0.ipAddress == currentHotspotGatewayIP)))
        }) {
            var enriched = try await adb.enrichDeviceDetails(liveWifi)
            if let gw = currentHotspotGatewayIP, enriched.ipAddress == gw {
                enriched.transport = .hotspot
                enriched.hotspotGatewayIP = gw
            }
            return enriched
        }

        // 3. Check fresh mDNS advertisement (handles port randomization after Wireless Debugging toggle/reboot)
        let mdnsMatches = mdnsServices.filter { svc in
            svc.kind == .tlsConnect && (
                (saved.mdnsServiceName != nil && svc.serviceName == saved.mdnsServiceName) ||
                (saved.ipAddress != nil && svc.host == saved.ipAddress) ||
                (currentHotspotGatewayIP != nil && svc.host == currentHotspotGatewayIP)
            )
        }
        for svc in mdnsMatches {
            let isHotspot = (svc.host == currentHotspotGatewayIP)
            if let connected = try? await connectManual(host: svc.host, port: svc.port, isHotspot: isHotspot) {
                return connected
            }
        }

        // 4. Try Mac's current Phone Hotspot gateway IP (e.g. when switching from home Wi-Fi to Phone Hotspot)
        if let gw = currentHotspotGatewayIP {
            let candidatePorts = Array(Set([saved.lastHotspotPort, 5555, saved.connectionPort].compactMap { $0 }))
            for port in candidatePorts {
                if let connected = try? await connectManual(host: gw, port: port, isHotspot: true) {
                    return connected
                }
            }
        }

        // 5. Fallback to saved IP & port
        if let ip = saved.ipAddress, let port = saved.connectionPort {
            return try await connectManual(host: ip, port: port, isHotspot: ip == saved.hotspotGatewayIP)
        }

        if let gw = currentHotspotGatewayIP {
            throw MirroringError.hotspotADBNotEnabled(gatewayIP: gw)
        }
        throw MirroringError.wirelessDebuggingDisabled
    }

    public func forgetDevice(_ device: AndroidDevice) async {
        if device.transport == .wifi || device.transport == .hotspot {
            try? await adb.disconnect(endpoint: device.serial)
        }
        await KeychainManager.shared.deleteSecret(forAccount: "companion.\(device.id)")
        await diagnostics.log(.info, category: "Pairing", "Forgot paired device \(device.id)")
    }
}
