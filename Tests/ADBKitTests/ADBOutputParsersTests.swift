@testable import ADBKit
@testable import MirroringCore
import Testing

@Suite("ADB Output Parsers Tests")
struct ADBOutputParsersTests {
    @Test("Parses adb devices -l for USB, Wi-Fi, and unauthorized")
    func parseDevicesListUSBAndWifi() {
        let sample = """
        List of devices attached
        R5CT123456A            device usb:1-1 product:dm1qxxx model:SM_S911B device:dm1q transport_id:1
        192.168.1.44:40211     device product:husky model:Pixel_8_Pro device:husky transport_id:2
        ABC999                 unauthorized usb:1-2 transport_id:3
        """
        let devices = ADBOutputParsers.parseDevicesList(sample)
        #expect(devices.count == 3)

        #expect(devices[0].serial == "R5CT123456A")
        #expect(devices[0].transport == .usb)
        #expect(devices[0].adbState == .device)
        #expect(devices[0].model == "SM S911B")

        #expect(devices[1].serial == "192.168.1.44:40211")
        #expect(devices[1].transport == .wifi)
        #expect(devices[1].ipAddress == "192.168.1.44")
        #expect(devices[1].connectionPort == 40211)

        #expect(devices[2].adbState == .unauthorized)
        #expect(!devices[2].isPaired)
    }

    @Test("Parses adb mdns services output")
    func parseMDNSServices() {
        let sample = """
        adb-R5CT123456A-xYz123\t_adb-tls-connect._tcp\t192.168.1.44:41905
        adb-R5CT123456A-xYz123\t_adb-tls-pairing._tcp.\t192.168.1.44:37112
        """
        let services = ADBOutputParsers.parseMDNSServices(sample)
        #expect(services.count == 2)
        #expect(services[0].kind == .tlsConnect)
        #expect(services[0].host == "192.168.1.44")
        #expect(services[0].port == 41905)
        #expect(services[1].kind == .tlsPairing)
        #expect(services[1].port == 37112)
    }

    @Test("Parses battery and keyguard power state")
    func parseBatteryAndPowerState() {
        let batterySample = """
        Current Battery Service state:
          AC powered: false
          USB powered: true
          Wireless powered: false
          status: 2
          level: 84
          scale: 100
        """
        let bat = ADBOutputParsers.parseBatteryDump(batterySample)
        #expect(bat.level == 84)
        #expect(bat.isCharging)
        #expect(bat.statusText == "Charging (USB)")

        let powerSample = """
        mWakefulness=Awake
        mInteractive=true
        isStatusBarKeyguard=true
        """
        let power = ADBOutputParsers.parsePowerAndKeyguardDump(powerSample)
        #expect(power.inferredPhysicalState(isMirroringWithScreenOff: true) == .secureLockScreen)
        #expect(power.inferredPhysicalState(isMirroringWithScreenOff: false) == .secureLockScreen)
    }
}
