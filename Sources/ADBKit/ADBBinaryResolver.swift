import Foundation
import MirroringCore

public struct ResolvedBinary: Sendable, Equatable {
    public let url: URL
    public let source: String
    public let versionOutput: String?

    public init(url: URL, source: String, versionOutput: String? = nil) {
        self.url = url
        self.source = source
        self.versionOutput = versionOutput
    }
}

/// Locates pinned/bundled or system ADB binaries without relying on interactive shell PATH.
public enum ADBBinaryResolver {
    public static func resolve(
        bundle: Bundle = .main,
        workingDirectory: String = FileManager.default.currentDirectoryPath,
        additionalSearchPaths: [String] = []
    ) -> ResolvedBinary? {
        let fm = FileManager.default
        var candidates: [(String, URL)] = []

        if let resURL = bundle.resourceURL {
            candidates.append(("Bundled Resources", resURL.appendingPathComponent("adb")))
            candidates.append(("Bundled Tools", resURL.appendingPathComponent("Tools/adb")))
        }
        candidates.append(("Bundled MacOS", bundle.bundleURL.appendingPathComponent("Contents/MacOS/adb")))

        // Development workspace relative paths
        let cwdURL = URL(fileURLWithPath: workingDirectory)
        candidates.append(("Vendored scrcpy v5.0.1", cwdURL.appendingPathComponent("Vendor/scrcpy/macos-x86_64/adb")))

        // Android SDK standard location
        let home = NSHomeDirectory()
        candidates.append(("Android SDK Platform-Tools", URL(fileURLWithPath: home + "/Library/Android/sdk/platform-tools/adb")))
        candidates.append(("Homebrew Intel", URL(fileURLWithPath: "/usr/local/bin/adb")))
        candidates.append(("Homebrew Apple Silicon", URL(fileURLWithPath: "/opt/homebrew/bin/adb")))

        for extra in additionalSearchPaths {
            candidates.append(("Custom Path", URL(fileURLWithPath: extra)))
        }

        for (source, url) in candidates {
            if fm.isExecutableFile(atPath: url.path) {
                return ResolvedBinary(url: url, source: source)
            }
        }
        return nil
    }
}
