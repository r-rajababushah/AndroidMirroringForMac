@testable import ADBKit
import Foundation
@testable import MirroringCore
import Testing

@Suite("Phase 2 Wireless & Recovery Tests")
struct DevicePairingAndRecoveryTests {
    @Test("Exponential backoff retry delays scale cleanly")
    func exponentialBackoffScales() {
        #expect(ConnectionRecoveryPolicy.retryDelayNanoseconds(attempt: 1) == 1_000_000_000)
        #expect(ConnectionRecoveryPolicy.retryDelayNanoseconds(attempt: 2) == 2_000_000_000)
        #expect(ConnectionRecoveryPolicy.retryDelayNanoseconds(attempt: 3) == 4_000_000_000)
        #expect(ConnectionRecoveryPolicy.retryDelayNanoseconds(attempt: 4) == 8_000_000_000)
        #expect(ConnectionRecoveryPolicy.retryDelayNanoseconds(attempt: 5) == 10_000_000_000)
    }

    @Test("Connection quality classifier distinguishes USB and Wi-Fi latency bands")
    func connectionQualityClassification() {
        #expect(ConnectionRecoveryPolicy.classifyQuality(transport: .usb, roundTripMs: 25) == .wired)
        #expect(ConnectionRecoveryPolicy.classifyQuality(transport: .wifi, roundTripMs: 8.5) == .excellent)
        #expect(ConnectionRecoveryPolicy.classifyQuality(transport: .wifi, roundTripMs: 24.0) == .good)
        #expect(ConnectionRecoveryPolicy.classifyQuality(transport: .wifi, roundTripMs: 65.0) == .fair)
        #expect(ConnectionRecoveryPolicy.classifyQuality(transport: .wifi, roundTripMs: 140.0) == .poor)
    }

    @Test("PairedDeviceStore supports add, rename, multi-device, and remove")
    func pairedDeviceStoreLifecycle() {
        let suiteName = "com.androidmirroring.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PairedDeviceStore(defaults: defaults)
        let d1 = AndroidDevice(serial: "192.168.1.10:35001", model: "Pixel 8", manufacturer: "Google", transport: .wifi, adbState: .device)
        let d2 = AndroidDevice(serial: "R5CT1234", model: "Galaxy S24", manufacturer: "Samsung", transport: .usb, adbState: .device)

        store.upsertPairedDevice(d1)
        store.upsertPairedDevice(d2)
        #expect(store.devices.count == 2)

        store.renameDevice(id: d1.id, newName: "Work Pixel")
        #expect(store.devices.first(where: { $0.id == d1.id })?.displayName == "Work Pixel")

        store.removeDevice(id: d2.id)
        #expect(store.devices.count == 1)
    }

    @Test("HotspotNetworkDetector parses Mac routing table and Android SoftAP/tether interfaces")
    func hotspotNetworkDetection() async {
        let netstatSample = """
        Routing tables

        Internet:
        Destination        Gateway            Flags               Netif Expire
        default            172.26.175.188     UGScg                 en0
        127.0.0.1          127.0.0.1          UH                    lo0
        172.26.175.175/32  link#6             UCS                   en0
        172.26.175.188     9e:e6:2c:2e:74:9   UHLWIir               en0   1134
        """
        let candidate = HotspotNetworkDetector.parseMacRoutingTable(
            netstatSample,
            localInterfaces: ["en0": "172.26.175.175"]
        )
        #expect(candidate != nil)
        #expect(candidate?.gatewayIP == "172.26.175.188")
        #expect(candidate?.interfaceName == "en0")
        #expect(candidate?.localIP == "172.26.175.175")
        #expect(candidate?.gatewayMAC == "9e:e6:2c:2e:74:9")
        #expect(candidate?.isLikelyPhoneHotspot == true)

        let androidIPOutput = """
        1: lo    inet 127.0.0.1/8 scope host lo\\       valid_lft forever preferred_lft forever
        9: rmnet_data0    inet 10.44.81.12/30 scope global rmnet_data0\\       valid_lft forever preferred_lft forever
        18: swlan0    inet 172.26.175.188/24 brd 172.26.175.255 scope global swlan0\\       valid_lft forever preferred_lft forever
        """
        let ifaces = HotspotNetworkDetector.parseAndroidIPv4Interfaces(androidIPOutput)
        #expect(ifaces.count == 1)
        #expect(ifaces[0].interfaceName == "swlan0")
        #expect(ifaces[0].ipv4Address == "172.26.175.188")
        #expect(ifaces[0].isHotspotOrTetherInterface == true)

        let selected = HotspotNetworkDetector.selectBestReachableIP(
            from: ifaces,
            macHotspotGatewayIP: candidate?.gatewayIP
        )
        #expect(selected?.ip == "172.26.175.188")
        #expect(selected?.isHotspot == true)

        // Live netstat probe on host should succeed cleanly
        let live = await HotspotNetworkDetector.detectCurrentCandidate()
        #expect(live != nil)
    }
}
