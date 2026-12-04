import ADBKit
import Foundation
import MirroringCore

/// Phase 1 Milestone managed scrcpy subprocess configuration & runner.
public struct ScrcpySessionConfiguration: Sendable, Equatable {
    public let serial: String
    public let windowTitle: String
    public let maxSize: Int
    public let maxFPS: Int
    public let videoBitRateBps: Int
    public let videoCodec: VideoCodecType
    public let audioEnabled: Bool
    public let audioCodec: AudioCodecType
    public let turnScreenOffOnStart: Bool
    public let stayAwake: Bool
    public let powerOffOnClose: Bool
    public let clipboardAutosync: Bool

    public init(
        serial: String,
        windowTitle: String,
        settings: MirroringSettings
    ) {
        self.serial = serial
        self.windowTitle = windowTitle
        self.maxSize = settings.effectiveMaxDimension
        self.maxFPS = settings.effectiveMaxFPS
        self.videoBitRateBps = settings.effectiveBitrateBps
        self.videoCodec = settings.videoCodec
        self.audioEnabled = settings.audioForwardingEnabled
        self.audioCodec = settings.audioCodec
        self.turnScreenOffOnStart = settings.turnPhysicalScreenOffOnStart
        self.stayAwake = settings.keepDeviceAwakeWhilePluggedIn
        self.powerOffOnClose = settings.disconnectDisplayBehavior == .keepScreenOff
        self.clipboardAutosync = settings.clipboardSyncEnabled
    }

    public func buildCLIArguments() throws -> [String] {
        let validSerial = try PathValidator.validateADBSerial(serial)
        var args: [String] = [
            "--serial", validSerial,
            "--window-title", windowTitle,
            "--video-codec=\(videoCodec.rawValue)",
            "--video-bit-rate=\(videoBitRateBps)",
        ]
        if maxSize > 0 {
            args.append("--max-size=\(maxSize)")
        }
        if maxFPS > 0 {
            args.append("--max-fps=\(maxFPS)")
        }
        if !audioEnabled {
            args.append("--no-audio")
        } else {
            args.append("--audio-codec=\(audioCodec.rawValue)")
        }
        if turnScreenOffOnStart {
            args.append("--turn-screen-off")
        }
        if stayAwake {
            args.append("--stay-awake")
        }
        if powerOffOnClose {
            args.append("--power-off-on-close")
        }
        if !clipboardAutosync {
            args.append("--no-clipboard-autosync")
        }
        return args
    }
}

/// Manages a pinned scrcpy v5.0.1 subprocess for Phase 1 & fallback operation.
public actor SubprocessScrcpyRunner {
    private var process: Process?
    private let diagnostics: DiagnosticsManager

    public init(diagnostics: DiagnosticsManager = .shared) {
        self.diagnostics = diagnostics
    }

    public var isRunning: Bool {
        process?.isRunning ?? false
    }

    public func start(
        configuration: ScrcpySessionConfiguration,
        onLog: @Sendable @escaping (String) -> Void,
        onExit: @Sendable @escaping (Int32) -> Void
    ) async throws {
        guard process == nil else {
            throw MirroringError.invalidInput(detail: "A mirroring subprocess is already running.")
        }
        guard let assets = ScrcpyBinaryResolver.resolve(), let scrcpyURL = assets.scrcpyBinaryURL else {
            throw MirroringError.scrcpyNotInstalled
        }
        guard let adb = ADBBinaryResolver.resolve() else {
            throw MirroringError.adbNotInstalled
        }

        let arguments = try configuration.buildCLIArguments()
        let proc = Process()
        proc.executableURL = scrcpyURL
        proc.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        env["ADB"] = adb.url.path
        env["SCRCPY_SERVER_PATH"] = assets.serverJarURL.path
        env["SCRCPY_ICON_DIR"] = scrcpyURL.deletingLastPathComponent().path
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [diagnostics] handle in
            let data = handle.availableData
            guard !data.isEmpty, let line = String(data: data, encoding: .utf8) else { return }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                onLog(trimmed)
                Task {
                    await diagnostics.log(.info, category: "scrcpy-subprocess", trimmed)
                }
            }
        }

        proc.terminationHandler = { [weak self] terminatedProc in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task {
                await self?.clearProcess()
                onExit(terminatedProc.terminationStatus)
            }
        }

        try proc.run()
        self.process = proc
        await diagnostics.log(.info, category: "scrcpy-subprocess", "Started scrcpy v\(ScrcpyVersion.pinned) for \(configuration.serial)")
    }

    public func stop() async {
        guard let proc = process else { return }
        if proc.isRunning {
            proc.terminate()
        }
        process = nil
        await diagnostics.log(.info, category: "scrcpy-subprocess", "Terminated scrcpy subprocess gracefully")
    }

    private func clearProcess() {
        process = nil
    }
}
