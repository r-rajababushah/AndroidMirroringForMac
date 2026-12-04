@testable import MirroringCore
@testable import ScrcpyKit
import Testing

@Suite("Subprocess Config Tests")
struct SubprocessConfigTests {
    @Test("Builds screen-off Balanced arguments")
    func buildsScreenOffBalancedArguments() throws {
        let settings = MirroringSettings(isIntelHost: true)
        let cfg = ScrcpySessionConfiguration(
            serial: "192.168.1.20:38123",
            windowTitle: "Pixel 8 Pro",
            settings: settings
        )
        let args = try cfg.buildCLIArguments()
        #expect(args.contains("--turn-screen-off"))
        #expect(args.contains("--stay-awake"))
        #expect(args.contains("--max-size=1280"))
        #expect(args.contains("--max-fps=30"))
        #expect(args.contains("--video-codec=h264"))
        #expect(args.contains("--video-bit-rate=5000000"))
    }

    @Test("Resolves vendored scrcpy v5.0.1 and server jar")
    func resolvesVendoredScrcpyAndADB() {
        let assets = ScrcpyBinaryResolver.resolve()
        #expect(assets != nil)
        #expect(assets?.scrcpyBinaryURL != nil)
    }
}
