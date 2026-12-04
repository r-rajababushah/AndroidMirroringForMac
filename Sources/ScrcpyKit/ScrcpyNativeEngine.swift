import ADBKit
import CoreVideo
import Foundation
import MirroringCore

public protocol ScrcpySessionDelegate: AnyObject, Sendable {
    func scrcpyEngine(_ engine: ScrcpyNativeEngine, didConnectDeviceName deviceName: String, initialSize: CGSize)
    func scrcpyEngine(_ engine: ScrcpyNativeEngine, didChangeVideoSize size: CGSize)
    func scrcpyEngine(_ engine: ScrcpyNativeEngine, didDecodeVideoFrame frame: DecodedVideoFrame)
    func scrcpyEngine(_ engine: ScrcpyNativeEngine, didUpdateStats stats: SessionStats)
    func scrcpyEngine(_ engine: ScrcpyNativeEngine, didReceiveClipboardText text: String)
    func scrcpyEngine(_ engine: ScrcpyNativeEngine, didTerminateWithError error: MirroringError?)
}

/// Native Swift scrcpy v5.0.1 engine: pushes pinned `scrcpy-server`, negotiates reverse/forward tunnels,
/// demuxes video/audio streams off the main thread, decodes natively via VideoToolbox/AudioToolbox, and injects controls.
public final class ScrcpyNativeEngine: @unchecked Sendable {
    public weak var delegate: ScrcpySessionDelegate?

    private let adb: ADBManager
    private let diagnostics: DiagnosticsManager
    public let audioEngine = AudioStreamEngine()

    private var serial: String = ""
    private var scidHex: String = ""
    private var usingForwardTunnel = false
    private var forwardPort: UInt16 = 0
    private var serverProcess: Process?

    private var videoSocket: BSDSocket?
    private var audioSocket: BSDSocket?
    private var controlSocket: BSDSocket?
    private var videoDecoder: VideoToolboxDecoder?

    private let controlWriteQueue = DispatchQueue(label: "com.androidmirroring.control.write", qos: .userInteractive)
    private let videoQueue = DispatchQueue(label: "com.androidmirroring.video.demux", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.androidmirroring.audio.demux", qos: .userInteractive)
    private let deviceMsgQueue = DispatchQueue(label: "com.androidmirroring.control.read", qos: .utility)

    private let stateLock = NSLock()
    private var isStopped = false
    private var currentStats = SessionStats()
    private var screenOffActive = false
    private var activeRecorder: MP4ScreenRecorder?
    private var lastDecodedFrame: DecodedVideoFrame?

    public init(adb: ADBManager = .shared, diagnostics: DiagnosticsManager = .shared) {
        self.adb = adb
        self.diagnostics = diagnostics
        audioEngine.onDecodedAudioBuffer = { [weak self] buffer, ptsUs in
            self?.stateLock.lock()
            let recorder = self?.activeRecorder
            self?.stateLock.unlock()
            recorder?.appendAudioBuffer(buffer, ptsUs: ptsUs)
        }
    }

    public func start(device: AndroidDevice, settings: MirroringSettings) async throws {
        let validSerial = try PathValidator.validateADBSerial(device.serial)
        self.serial = validSerial
        stateLock.withLock {
            isStopped = false
            screenOffActive = settings.turnPhysicalScreenOffOnStart
            currentStats = SessionStats(
                videoCodec: settings.videoCodec,
                audioCodec: settings.audioForwardingEnabled ? settings.audioCodec : nil,
                audioEnabled: settings.audioForwardingEnabled,
                physicalDisplayState: settings.turnPhysicalScreenOffOnStart ? .physicalScreenOffMirroring : .physicalScreenOn,
                connectionQuality: device.transport == .usb ? .wired : .unknown,
                sessionStartedAt: Date()
            )
        }

        guard let assets = ScrcpyBinaryResolver.resolve() else {
            throw MirroringError.scrcpyServerMissing(expectedVersion: ScrcpyVersion.pinned)
        }
        let adbResolved = try await adb.resolveADB()

        // 1. Push pinned scrcpy-server v5.0.1
        let remoteServerPath = "/data/local/tmp/scrcpy-server.jar"
        try await adb.push(serial: validSerial, localPath: assets.serverJarURL.path, remotePath: remoteServerPath, timeoutSeconds: 20)

        // 2. Generate 31-bit SCID and establish tunnel (prefer reverse, fallback to forward)
        let scid = UInt32.random(in: 1...0x7FFF_FFFF)
        scidHex = String(format: "%08x", scid)
        let abstractSocketName = "localabstract:scrcpy_\(scidHex)"

        var listener: BSDTCPListener?
        do {
            let tcpListener = try BSDTCPListener()
            try await adb.reverse(serial: validSerial, remote: abstractSocketName, local: "tcp:\(tcpListener.port)")
            listener = tcpListener
            usingForwardTunnel = false
            forwardPort = tcpListener.port
        } catch {
            // Automatic adb forward fallback
            let allocatedPort = try Self.allocateFreeLoopbackPort()
            try await adb.forward(serial: validSerial, local: "tcp:\(allocatedPort)", remote: abstractSocketName)
            usingForwardTunnel = true
            forwardPort = allocatedPort
            await diagnostics.log(.info, category: "ScrcpyEngine", "adb reverse unavailable; using forward tunnel port \(allocatedPort)")
        }

        // 3. Build server command arguments strictly matching scrcpy v5.0.1 Options.java
        let wantAudio = settings.audioForwardingEnabled && device.supportsAudioForwarding
        var serverParams: [String] = [
            "CLASSPATH=\(remoteServerPath)",
            "app_process",
            "/",
            "com.genymobile.scrcpy.Server",
            ScrcpyWireConstants.serverVersion,
            "scid=\(scidHex)",
            "log_level=info",
            "video=true",
            "video_codec=\(settings.videoCodec.rawValue)",
            "video_bit_rate=\(settings.effectiveBitrateBps)",
            "audio=\(wantAudio ? "true" : "false")",
            "control=true",
            "stay_awake=\(settings.keepDeviceAwakeWhilePluggedIn ? "true" : "false")",
            "power_off_on_close=\(settings.disconnectDisplayBehavior == .keepScreenOff ? "true" : "false")",
            "clipboard_autosync=\(settings.clipboardSyncEnabled ? "true" : "false")",
            "cleanup=true",
        ]
        if settings.effectiveMaxDimension > 0 {
            serverParams.append("max_size=\(settings.effectiveMaxDimension)")
        }
        if settings.effectiveMaxFPS > 0 {
            serverParams.append("max_fps=\(settings.effectiveMaxFPS)")
        }
        if wantAudio {
            let effectiveAudioCodec: AudioCodecType = settings.audioCodec == .opus ? .aac : settings.audioCodec
            serverParams.append("audio_codec=\(effectiveAudioCodec.rawValue)")
        }
        if usingForwardTunnel {
            serverParams.append("tunnel_forward=true")
        }

        let proc = Process()
        proc.executableURL = adbResolved.url
        proc.arguments = ["-s", validSerial, "shell"] + serverParams
        let stderrPipe = Pipe()
        proc.standardOutput = stderrPipe
        proc.standardError = stderrPipe
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self, diagnostics] handle in
            let data = handle.availableData
            guard !data.isEmpty, let msg = String(data: data, encoding: .utf8) else { return }
            let clean = msg.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                Task { await diagnostics.log(.debug, category: "scrcpy-server", clean) }
                if clean.contains("does not match the client") {
                    self?.terminateWithError(.protocolMismatch(expected: ScrcpyWireConstants.serverVersion, actual: "unknown"))
                }
            }
        }
        proc.terminationHandler = { [weak self] terminated in
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.stateLock.lock()
            let alreadyStopped = self.isStopped
            self.stateLock.unlock()
            if !alreadyStopped {
                let err: MirroringError? = terminated.terminationStatus == 0 ? nil : .wifiInterrupted
                self.terminateWithError(err)
            }
        }
        try proc.run()
        self.serverProcess = proc

        // 4. Open sockets in exact DesktopConnection.java order: video -> audio -> control
        do {
            let vSock: BSDSocket
            let aSock: BSDSocket?
            let cSock: BSDSocket

            if let listener {
                vSock = try await Task.detached(priority: .userInitiated) { try listener.accept(timeoutSeconds: 12.0) }.value
                aSock = wantAudio ? try await Task.detached(priority: .userInitiated) { try listener.accept(timeoutSeconds: 12.0) }.value : nil
                cSock = try await Task.detached(priority: .userInitiated) { try listener.accept(timeoutSeconds: 12.0) }.value
                listener.close()
            } else {
                let port = forwardPort
                vSock = try await Task.detached(priority: .userInitiated) { try BSDSocket.connectLoopback(port: port, timeoutSeconds: 8.0) }.value
                // Forward tunnel sends 1 dummy byte on the first socket
                _ = try vSock.readExact(1)
                aSock = wantAudio ? try await Task.detached(priority: .userInitiated) { try BSDSocket.connectLoopback(port: port, timeoutSeconds: 8.0) }.value : nil
                cSock = try await Task.detached(priority: .userInitiated) { try BSDSocket.connectLoopback(port: port, timeoutSeconds: 8.0) }.value
            }

            self.videoSocket = vSock
            self.audioSocket = aSock
            self.controlSocket = cSock

            // 5. Read 64-byte device name on first socket (videoSocket)
            let nameData = try vSock.readExact(ScrcpyWireConstants.deviceNameFieldLength)
            let deviceName = String(bytes: nameData.prefix(while: { $0 != 0 }), encoding: .utf8) ?? device.displayName

            // 6. Initialize VideoToolbox decoder
            let decoder = VideoToolboxDecoder(
                codec: settings.videoCodec,
                preferHardwareAcceleration: settings.enableHardwareAcceleration,
                allowSoftwareFallback: settings.softwareFallbackEnabled
            )
            decoder.onRequestKeyframeReset = { [weak self] in
                self?.sendControl(.resetVideo)
            }
            decoder.onDecodedFrame = { [weak self] frame in
                self?.handleDecodedFrame(frame)
            }
            self.videoDecoder = decoder

            audioEngine.setVolume(settings.audioVolume, muted: settings.audioMuted)

            // 7. Start dedicated I/O loops off the main thread
            startVideoLoop(socket: vSock, deviceName: deviceName, decoder: decoder)
            if let aSock {
                startAudioLoop(socket: aSock)
            } else if !device.supportsAudioForwarding && settings.audioForwardingEnabled {
                updateAudioUnavailable("Android 11+ required for audio capture")
            }
            startControlDeviceMessageLoop(socket: cSock)

            // 8. Apply physical screen-off immediately on start if configured
            if settings.turnPhysicalScreenOffOnStart {
                sendControl(.setDisplayPower(on: false))
            }

            await diagnostics.log(.info, category: "ScrcpyEngine", "Native session active for \(deviceName) (codec=\(settings.videoCodec.rawValue), forward=\(usingForwardTunnel))")
        } catch {
            await stop()
            if let mErr = error as? MirroringError {
                throw mErr
            }
            throw MirroringError.connectionTimeout(endpoint: device.displayName)
        }
    }

    public func stop() async {
        let (alreadyStopped, recorder) = stateLock.withLock { () -> (Bool, MP4ScreenRecorder?) in
            if isStopped {
                return (true, nil)
            }
            isStopped = true
            let rec = activeRecorder
            activeRecorder = nil
            return (false, rec)
        }
        guard !alreadyStopped else { return }

        _ = try? await recorder?.finish()

        videoSocket?.close()
        audioSocket?.close()
        controlSocket?.close()
        videoSocket = nil
        audioSocket = nil
        controlSocket = nil

        videoDecoder?.invalidate()
        videoDecoder = nil
        audioEngine.stop()

        if let proc = serverProcess, proc.isRunning {
            proc.terminate()
        }
        serverProcess = nil

        if !serial.isEmpty && !scidHex.isEmpty {
            if usingForwardTunnel {
                await adb.removeForward(serial: serial, local: "tcp:\(forwardPort)")
            } else {
                await adb.removeReverse(serial: serial, remote: "localabstract:scrcpy_\(scidHex)")
            }
        }
    }

    public func sendControl(_ message: ScrcpyControlMessage) {
        let payload = ControlMessageSerializer.serialize(message)
        controlWriteQueue.async { [weak self] in
            guard let self, let sock = self.controlSocket else { return }
            try? sock.writeAll(payload)
        }
        if case let .setDisplayPower(on) = message {
            stateLock.lock()
            screenOffActive = !on
            currentStats.physicalDisplayState = on ? .physicalScreenOn : .physicalScreenOffMirroring
            let snapshot = currentStats
            stateLock.unlock()
            delegate?.scrcpyEngine(self, didUpdateStats: snapshot)
        }
    }

    public func setAudioVolume(_ volume: Double, muted: Bool) {
        audioEngine.setVolume(volume, muted: muted)
    }

    public func latestPixelBuffer() -> CVPixelBuffer? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastDecodedFrame?.pixelBuffer
    }

    public func startRecording(
        directoryPath: String,
        deviceName: String,
        bitrateBps: Int,
        includeAudio: Bool
    ) throws -> URL {
        stateLock.lock()
        let width = max(2, currentStats.resolutionWidth)
        let height = max(2, currentStats.resolutionHeight)
        let audioActive = includeAudio && currentStats.audioEnabled
        stateLock.unlock()

        let recorder = try MP4ScreenRecorder(
            outputDirectoryPath: directoryPath,
            deviceName: deviceName,
            width: width,
            height: height,
            bitrateBps: bitrateBps,
            includeAudio: audioActive
        )
        stateLock.lock()
        activeRecorder = recorder
        stateLock.unlock()
        return recorder.outputURL
    }

    public func stopRecording() async throws -> URL? {
        let recorder = stateLock.withLock { () -> MP4ScreenRecorder? in
            let rec = activeRecorder
            activeRecorder = nil
            return rec
        }
        guard let recorder else { return nil }
        return try await recorder.finish()
    }

    private func startVideoLoop(socket: BSDSocket, deviceName: String, decoder: VideoToolboxDecoder) {
        videoQueue.async { [weak self] in
            guard let self else { return }
            do {
                let codecData = try socket.readExact(4)
                let rawCodec = codecData.readBigEndianUInt32(at: 0)
                if rawCodec == 0 || rawCodec == 1 {
                    self.terminateWithError(.videoDecoderFailure(reason: "Device video stream disabled or failed to configure"))
                    return
                }
                guard let videoCodec = VideoCodecType.allCases.first(where: { $0.fourCC == rawCodec }) else {
                    self.terminateWithError(.unsupportedCodec(codec: String(format: "0x%08x", rawCodec)))
                    return
                }

                // Initial session packet (12 bytes)
                let initialHeader = try socket.readExact(ScrcpyWireConstants.packetHeaderSize)
                let initialParsed = try ScrcpyPacketHeader.parse(initialHeader)
                guard case let .session(initW, initH, _) = initialParsed else {
                    self.terminateWithError(.protocolMismatch(expected: "Session Packet", actual: "Media Packet"))
                    return
                }

                self.updateResolution(width: initW, height: initH, codec: videoCodec)
                self.delegate?.scrcpyEngine(self, didConnectDeviceName: deviceName, initialSize: CGSize(width: initW, height: initH))

                var byteCountWindow: UInt64 = 0
                var frameCountWindow: Int = 0
                var windowStart = CFAbsoluteTimeGetCurrent()

                while !self.shouldStop() {
                    let hdr = try socket.readExact(ScrcpyWireConstants.packetHeaderSize)
                    let parsed = try ScrcpyPacketHeader.parse(hdr)
                    switch parsed {
                    case let .session(w, h, _):
                        self.updateResolution(width: w, height: h, codec: videoCodec)
                        self.delegate?.scrcpyEngine(self, didChangeVideoSize: CGSize(width: w, height: h))

                    case let .media(ptsUs, isConfig, _, size):
                        let payload = try socket.readExact(size)
                        byteCountWindow += UInt64(size)
                        if !isConfig {
                            frameCountWindow += 1
                        }
                        do {
                            try decoder.decodePacket(payload, ptsUs: ptsUs, isConfig: isConfig)
                        } catch {
                            self.stateLock.lock()
                            self.currentStats.droppedFrames += 1
                            self.stateLock.unlock()
                        }

                        let now = CFAbsoluteTimeGetCurrent()
                        let elapsed = now - windowStart
                        if elapsed >= 1.0 {
                            let fps = Double(frameCountWindow) / elapsed
                            let mbps = (Double(byteCountWindow) * 8.0) / (elapsed * 1_000_000.0)
                            self.stateLock.lock()
                            self.currentStats.measuredFPS = fps
                            self.currentStats.estimatedBitrateMbps = mbps
                            let snapshot = self.currentStats
                            self.stateLock.unlock()
                            self.delegate?.scrcpyEngine(self, didUpdateStats: snapshot)
                            byteCountWindow = 0
                            frameCountWindow = 0
                            windowStart = now
                        }
                    }
                }
            } catch let err as MirroringError {
                self.terminateWithError(err)
            } catch {
                self.terminateWithError(.wifiInterrupted)
            }
        }
    }

    private func startAudioLoop(socket: BSDSocket) {
        audioQueue.async { [weak self] in
            guard let self else { return }
            do {
                let codecData = try socket.readExact(4)
                let rawCodec = codecData.readBigEndianUInt32(at: 0)
                if rawCodec == 0 {
                    self.updateAudioUnavailable("Audio capture disabled on Android (unsupported or Android < 11)")
                    return
                }
                if rawCodec == 1 {
                    self.updateAudioUnavailable("Android audio encoder configuration failed")
                    return
                }
                guard let audioCodec = AudioCodecType.allCases.first(where: { $0.fourCC == rawCodec }) else {
                    self.updateAudioUnavailable("Unsupported audio codec 0x\(String(rawCodec, radix: 16))")
                    return
                }
                try self.audioEngine.configure(codec: audioCodec)
                self.stateLock.lock()
                self.currentStats.audioCodec = audioCodec
                self.currentStats.audioEnabled = true
                self.currentStats.audioUnavailableReason = nil
                self.stateLock.unlock()

                while !self.shouldStop() {
                    let hdr = try socket.readExact(ScrcpyWireConstants.packetHeaderSize)
                    let parsed = try ScrcpyPacketHeader.parse(hdr)
                    if case let .media(ptsUs, isConfig, _, size) = parsed {
                        let payload = try socket.readExact(size)
                        try self.audioEngine.processPacket(payload, ptsUs: ptsUs, isConfig: isConfig)
                    }
                }
            } catch let err as MirroringError {
                self.updateAudioUnavailable(err.title)
            } catch {
                self.updateAudioUnavailable("Audio stream ended")
            }
        }
    }

    private func startControlDeviceMessageLoop(socket: BSDSocket) {
        deviceMsgQueue.async { [weak self] in
            guard let self else { return }
            var buffer = Data()
            while !self.shouldStop() {
                do {
                    let chunk = try socket.readAvailable()
                    if chunk.isEmpty { continue }
                    buffer.append(chunk)

                    parseLoop: while true {
                        switch try DeviceMessageParser.parse(from: buffer) {
                        case .needMoreBytes:
                            break parseLoop
                        case let .message(msg, consumed):
                            buffer.removeFirst(consumed)
                            if case let .clipboard(text) = msg {
                                self.delegate?.scrcpyEngine(self, didReceiveClipboardText: text)
                            }
                        }
                    }
                } catch {
                    break
                }
            }
        }
    }

    private func handleDecodedFrame(_ frame: DecodedVideoFrame) {
        stateLock.lock()
        lastDecodedFrame = frame
        currentStats.decodedFrames += 1
        currentStats.hardwareDecoderActive = frame.isHardwareAccelerated
        currentStats.decoderName = frame.isHardwareAccelerated ? "VideoToolbox (Hardware)" : "VideoToolbox (Software Fallback)"
        currentStats.lastFrameLatencyMs = frame.decodeDurationMs
        let recorder = activeRecorder
        stateLock.unlock()

        recorder?.appendVideoFrame(frame.pixelBuffer, ptsUs: frame.presentationTimeUs)
        delegate?.scrcpyEngine(self, didDecodeVideoFrame: frame)
    }

    private func updateResolution(width: Int, height: Int, codec: VideoCodecType) {
        stateLock.lock()
        currentStats.resolutionWidth = width
        currentStats.resolutionHeight = height
        currentStats.videoCodec = codec
        let snapshot = currentStats
        stateLock.unlock()
        delegate?.scrcpyEngine(self, didUpdateStats: snapshot)
    }

    private func updateAudioUnavailable(_ reason: String) {
        stateLock.lock()
        currentStats.audioEnabled = false
        currentStats.audioUnavailableReason = reason
        let snapshot = currentStats
        stateLock.unlock()
        delegate?.scrcpyEngine(self, didUpdateStats: snapshot)
    }

    private func shouldStop() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isStopped
    }

    private func terminateWithError(_ error: MirroringError?) {
        stateLock.lock()
        if isStopped {
            stateLock.unlock()
            return
        }
        stateLock.unlock()
        delegate?.scrcpyEngine(self, didTerminateWithError: error)
    }

    private static func allocateFreeLoopbackPort() throws -> UInt16 {
        let listener = try BSDTCPListener()
        let port = listener.port
        listener.close()
        return port
    }
}
