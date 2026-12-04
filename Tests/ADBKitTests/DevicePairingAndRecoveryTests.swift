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
}
