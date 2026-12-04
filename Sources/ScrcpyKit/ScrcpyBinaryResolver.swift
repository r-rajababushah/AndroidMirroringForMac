import Foundation
import MirroringCore

public enum ScrcpyVersion {
    public static let pinned = "5.0.1"
}

public struct ResolvedScrcpyAssets: Sendable, Equatable {
    public let scrcpyBinaryURL: URL?
    public let serverJarURL: URL
    public let source: String

    public init(scrcpyBinaryURL: URL?, serverJarURL: URL, source: String) {
        self.scrcpyBinaryURL = scrcpyBinaryURL
        self.serverJarURL = serverJarURL
        self.source = source
    }
}

public enum ScrcpyBinaryResolver {
    public static func resolve(
        bundle: Bundle = .main,
        workingDirectory: String = FileManager.default.currentDirectoryPath
    ) -> ResolvedScrcpyAssets? {
        let fm = FileManager.default
        let cwdURL = URL(fileURLWithPath: workingDirectory)

        var serverCandidates: [(String, URL)] = []
        if let resURL = bundle.resourceURL {
            serverCandidates.append(("Bundled Resources", resURL.appendingPathComponent("scrcpy-server")))
            serverCandidates.append(("Bundled Tools", resURL.appendingPathComponent("Tools/scrcpy-server")))
        }
        serverCandidates.append(("Vendored scrcpy v5.0.1", cwdURL.appendingPathComponent("Vendor/scrcpy/macos-x86_64/scrcpy-server")))
        serverCandidates.append(("Vendored Server Jar", cwdURL.appendingPathComponent("Vendor/scrcpy/scrcpy-server-v5.0.1")))
        serverCandidates.append(("Homebrew Intel", URL(fileURLWithPath: "/usr/local/share/scrcpy/scrcpy-server")))
        serverCandidates.append(("Homebrew Apple Silicon", URL(fileURLWithPath: "/opt/homebrew/share/scrcpy/scrcpy-server")))

        var resolvedServer: (String, URL)?
        for (source, url) in serverCandidates {
            if fm.fileExists(atPath: url.path) {
                resolvedServer = (source, url)
                break
            }
        }
        guard let (source, serverURL) = resolvedServer else {
            return nil
        }

        var binaryCandidates: [URL] = []
        if let resURL = bundle.resourceURL {
            binaryCandidates.append(resURL.appendingPathComponent("scrcpy"))
            binaryCandidates.append(resURL.appendingPathComponent("Tools/scrcpy"))
        }
        binaryCandidates.append(bundle.bundleURL.appendingPathComponent("Contents/MacOS/scrcpy"))
        binaryCandidates.append(cwdURL.appendingPathComponent("Vendor/scrcpy/macos-x86_64/scrcpy"))
        binaryCandidates.append(URL(fileURLWithPath: "/usr/local/bin/scrcpy"))
        binaryCandidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/scrcpy"))

        let binaryURL = binaryCandidates.first { fm.isExecutableFile(atPath: $0.path) }
        return ResolvedScrcpyAssets(scrcpyBinaryURL: binaryURL, serverJarURL: serverURL, source: source)
    }
}
