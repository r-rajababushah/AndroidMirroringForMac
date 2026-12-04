@testable import CompanionBridge
import Testing

@Suite("CompanionBridge Tests")
struct CompanionBridgeTests {
    @Test("Protocol version present")
    func protocolVersionPresent() {
        #expect(CompanionBridgeVersion.protocolVersion == 1)
    }
}
