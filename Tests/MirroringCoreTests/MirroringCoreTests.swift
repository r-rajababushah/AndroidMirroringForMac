@testable import MirroringCore
import Testing

@Suite("MirroringCore Tests")
struct MirroringCoreTests {
    @Test("Intel default profile is Balanced")
    func intelDefaultProfileIsBalanced() {
        #expect(PerformanceProfile.recommendedDefault(isIntel: true) == .balanced)
        #expect(PerformanceProfile.recommendedDefault(isIntel: false) == .highQuality)
        let intelSettings = MirroringSettings(isIntelHost: true)
        #expect(intelSettings.performanceProfile == .balanced)
        #expect(intelSettings.videoCodec == .h264)
        #expect(intelSettings.turnPhysicalScreenOffOnStart)
    }

    @Test("SystemCapabilityProbe detects host architecture")
    func systemCapabilityProbeDetectsArchitecture() {
        let caps = SystemCapabilityProbe.detect()
        #expect(!caps.macOSVersionString.isEmpty)
        #expect(caps.logicalCores > 0)
        #expect(caps.physicalMemoryBytes > 0)
        #if arch(x86_64)
        #expect(caps.isIntel)
        #expect(caps.architecture == "x86_64")
        #endif
    }

    @Test("PathValidator rejects path traversal and shell injection")
    func pathValidatorRejectsTraversalAndInjection() throws {
        #expect(throws: Error.self) {
            try PathValidator.sanitizeAndroidDestinationDirectory("/sdcard/../system")
        }
        #expect(throws: Error.self) {
            try PathValidator.sanitizeAndroidDestinationDirectory("/data/local/tmp")
        }
        #expect(
            try PathValidator.sanitizeAndroidDestinationDirectory("/sdcard/Download/Docs/") == "/sdcard/Download/Docs"
        )
        #expect(throws: Error.self) {
            try PathValidator.sanitizeFilename("../evil.sh")
        }
        #expect(throws: Error.self) {
            try PathValidator.sanitizeFilename("a/b.txt")
        }
        #expect(try PathValidator.sanitizeFilename("photo.jpg") == "photo.jpg")

        #expect(throws: Error.self) {
            try PathValidator.validateADBSerial("-e;rm -rf")
        }
        #expect(try PathValidator.validateADBSerial("192.168.1.25:38911") == "192.168.1.25:38911")
        #expect(throws: Error.self) {
            try PathValidator.validatePairingCode("12ab56")
        }
        #expect(try PathValidator.validatePairingCode("123456") == "123456")
        #expect(PathValidator.isValidPackageName("com.whatsapp"))
        #expect(!PathValidator.isValidPackageName("com.whatsapp; rm -rf"))
    }

    @Test("DiagnosticsManager redacts pairing codes and tokens")
    func diagnosticsSanitizesPairingCodeAndTokens() {
        let raw = "adb pair 192.168.1.50:41234 987654 token=secret123"
        let clean = DiagnosticsManager.sanitizeMessage(raw)
        #expect(!clean.contains("987654"))
        #expect(!clean.contains("secret123"))
        #expect(clean.contains("[REDACTED_CODE]"))
        #expect(clean.contains("token=[REDACTED]"))
    }
}
