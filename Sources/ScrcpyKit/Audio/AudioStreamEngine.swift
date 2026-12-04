import AudioToolbox
@preconcurrency import AVFoundation
import Foundation
import MirroringCore

/// Native macOS audio decoder and playback engine supporting RAW PCM, AAC, and FLAC via AudioToolbox + AVAudioEngine.
/// Automatically handles AirPods, Bluetooth headphones, wired headphones, and Mac speaker route changes.
public final class AudioStreamEngine: @unchecked Sendable {
    private let sampleRate: Double = 48_000.0
    private let channels: AVAudioChannelCount = 2

    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let outputFormat: AVAudioFormat

    private var codec: AudioCodecType?
    private var audioConverter: AudioConverterRef?
    private var magicCookie: Data?

    private let stateLock = NSLock()
    private var scheduledBuffersCount = 0
    private var isStarted = false
    private var volume: Float = 1.0
    private var isMuted: Bool = false
    private var routeObserver: NSObjectProtocol?

    /// Optional callback receiving decoded Float32 stereo 48kHz PCM buffers (e.g. for MP4 screen recording).
    public var onDecodedAudioBuffer: (@Sendable (AVAudioPCMBuffer, UInt64) -> Void)?

    public init() {
        self.outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )!
        audioEngine.attach(playerNode)
        audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: outputFormat)

        routeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    deinit {
        if let observer = routeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        stop()
    }

    public func configure(codec: AudioCodecType) throws {
        stateLock.lock()
        self.codec = codec
        stateLock.unlock()

        destroyConverter()

        if codec == .opus {
            throw MirroringError.unsupportedCodec(codec: "opus (select AAC or Raw PCM in Settings → Audio for native engine)")
        }

        try startEngineIfNeeded()
    }

    public func setVolume(_ newVolume: Double, muted: Bool) {
        stateLock.lock()
        volume = Float(max(0.0, min(1.0, newVolume)))
        isMuted = muted
        let effective = muted ? 0.0 : volume
        stateLock.unlock()
        playerNode.volume = effective
    }

    public func stop() {
        stateLock.lock()
        isStarted = false
        scheduledBuffersCount = 0
        stateLock.unlock()

        playerNode.stop()
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        destroyConverter()
    }

    public func processPacket(_ payload: Data, ptsUs: UInt64, isConfig: Bool) throws {
        stateLock.lock()
        let activeCodec = codec
        stateLock.unlock()

        guard let activeCodec else { return }

        if isConfig {
            if activeCodec == .aac || activeCodec == .flac {
                try buildAudioConverter(codec: activeCodec, magicCookie: payload)
            }
            return
        }

        switch activeCodec {
        case .raw:
            try enqueueRawInt16PCM(payload, ptsUs: ptsUs)
        case .aac, .flac:
            if audioConverter == nil {
                try buildAudioConverter(codec: activeCodec, magicCookie: nil)
            }
            try decodeCompressedPacket(payload, ptsUs: ptsUs)
        case .opus:
            break
        }
    }

    private func startEngineIfNeeded() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        if !audioEngine.isRunning {
            audioEngine.prepare()
            try audioEngine.start()
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
        playerNode.volume = isMuted ? 0.0 : volume
        isStarted = true
    }

    private func handleConfigurationChange() {
        stateLock.lock()
        let shouldRestart = isStarted
        stateLock.unlock()
        guard shouldRestart else { return }
        audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: outputFormat)
        try? startEngineIfNeeded()
    }

    private func enqueueRawInt16PCM(_ data: Data, ptsUs: UInt64) throws {
        let bytesPerFrame = 4 // 2 channels * 2 bytes (Int16)
        let frameCount = data.count / bytesPerFrame
        guard frameCount > 0 else { return }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(frameCount)) else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        guard let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else { return }

        data.withUnsafeBytes { rawPtr in
            let samples = rawPtr.bindMemory(to: Int16.self)
            let scale: Float = 1.0 / 32768.0
            for i in 0..<frameCount {
                left[i] = Float(Int16(littleEndian: samples[i * 2])) * scale
                right[i] = Float(Int16(littleEndian: samples[i * 2 + 1])) * scale
            }
        }
        schedulePCMBuffer(buffer, ptsUs: ptsUs)
    }

    private func buildAudioConverter(codec: AudioCodecType, magicCookie: Data?) throws {
        destroyConverter()
        self.magicCookie = magicCookie

        var inDesc = AudioStreamBasicDescription()
        inDesc.mSampleRate = sampleRate
        inDesc.mChannelsPerFrame = 2
        if codec == .aac {
            inDesc.mFormatID = kAudioFormatMPEG4AAC
            inDesc.mFormatFlags = AudioFormatFlags(MPEG4ObjectID.AAC_LC.rawValue)
            inDesc.mFramesPerPacket = 1024
        } else if codec == .flac {
            inDesc.mFormatID = kAudioFormatFLAC
            inDesc.mFramesPerPacket = 4096
        }

        var outDesc = AudioStreamBasicDescription()
        outDesc.mSampleRate = sampleRate
        outDesc.mFormatID = kAudioFormatLinearPCM
        outDesc.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        outDesc.mBitsPerChannel = 32
        outDesc.mChannelsPerFrame = 2
        outDesc.mBytesPerFrame = 8
        outDesc.mFramesPerPacket = 1
        outDesc.mBytesPerPacket = 8

        var converter: AudioConverterRef?
        let status = AudioConverterNew(&inDesc, &outDesc, &converter)
        guard status == noErr, let converter else {
            throw MirroringError.audioForwardingFailure(reason: "AudioConverterNew failed (\(status))")
        }

        if let cookie = magicCookie, !cookie.isEmpty {
            let cookieStatus = cookie.withUnsafeBytes { ptr in
                AudioConverterSetProperty(
                    converter,
                    kAudioConverterDecompressionMagicCookie,
                    UInt32(cookie.count),
                    ptr.baseAddress!
                )
            }
            if cookieStatus != noErr && codec == .aac {
                // Retry wrapping raw AudioSpecificConfig in ESDS if needed by macOS AudioConverter
                let esds = Self.wrapAudioSpecificConfigInESDS(cookie)
                _ = esds.withUnsafeBytes { ptr in
                    AudioConverterSetProperty(
                        converter,
                        kAudioConverterDecompressionMagicCookie,
                        UInt32(esds.count),
                        ptr.baseAddress!
                    )
                }
            }
        }

        self.audioConverter = converter
    }

    private func decodeCompressedPacket(_ packetData: Data, ptsUs: UInt64) throws {
        guard let converter = audioConverter else { return }

        final class InputProvider {
            let data: Data
            var consumed = false
            var packetDesc: AudioStreamPacketDescription
            init(data: Data) {
                self.data = data
                self.packetDesc = AudioStreamPacketDescription(
                    mStartOffset: 0,
                    mVariableFramesInPacket: 0,
                    mDataByteSize: UInt32(data.count)
                )
            }
        }

        let provider = InputProvider(data: packetData)
        let maxFrames: UInt32 = 4096
        let outBytesSize = Int(maxFrames) * 8
        var outStorage = Data(count: outBytesSize)
        var ioOutputDataPackets = maxFrames

        let status: OSStatus = outStorage.withUnsafeMutableBytes { outRawPtr in
            var outBufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 2,
                    mDataByteSize: UInt32(outBytesSize),
                    mData: outRawPtr.baseAddress
                )
            )
            let providerPtr = Unmanaged.passUnretained(provider).toOpaque()
            return AudioConverterFillComplexBuffer(
                converter,
                { _, ioNumberDataPackets, ioData, outDataPacketDescription, inUserData in
                    guard let inUserData else { return -1 }
                    let ctx = Unmanaged<InputProvider>.fromOpaque(inUserData).takeUnretainedValue()
                    if ctx.consumed {
                        ioNumberDataPackets.pointee = 0
                        return noErr
                    }
                    ctx.consumed = true
                    ioNumberDataPackets.pointee = 1
                    ctx.data.withUnsafeBytes { srcPtr in
                        ioData.pointee.mNumberBuffers = 1
                        ioData.pointee.mBuffers.mNumberChannels = 2
                        ioData.pointee.mBuffers.mDataByteSize = UInt32(ctx.data.count)
                        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: srcPtr.baseAddress)
                    }
                    if let outDesc = outDataPacketDescription {
                        withUnsafeMutablePointer(to: &ctx.packetDesc) { descPtr in
                            outDesc.pointee = descPtr
                        }
                    }
                    return noErr
                },
                providerPtr,
                &ioOutputDataPackets,
                &outBufferList,
                nil
            )
        }

        if status != noErr && ioOutputDataPackets == 0 {
            return
        }

        let frames = Int(ioOutputDataPackets)
        guard frames > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(frames)),
              let left = pcm.floatChannelData?[0],
              let right = pcm.floatChannelData?[1] else {
            return
        }
        pcm.frameLength = AVAudioFrameCount(frames)
        outStorage.withUnsafeBytes { rawPtr in
            let floats = rawPtr.bindMemory(to: Float.self)
            for i in 0..<frames {
                left[i] = floats[i * 2]
                right[i] = floats[i * 2 + 1]
            }
        }
        schedulePCMBuffer(pcm, ptsUs: ptsUs)
    }

    private func schedulePCMBuffer(_ buffer: AVAudioPCMBuffer, ptsUs: UInt64) {
        onDecodedAudioBuffer?(buffer, ptsUs)

        stateLock.lock()
        let pending = scheduledBuffersCount
        let started = isStarted
        if pending > 5 {
            // Drop excess stale audio buffer to maintain tight AV sync without unbounded drift.
            stateLock.unlock()
            return
        }
        scheduledBuffersCount += 1
        stateLock.unlock()

        guard started else { return }
        if !audioEngine.isRunning {
            try? startEngineIfNeeded()
        }
        playerNode.scheduleBuffer(buffer) { [weak self] in
            self?.stateLock.lock()
            if let self, self.scheduledBuffersCount > 0 {
                self.scheduledBuffersCount -= 1
            }
            self?.stateLock.unlock()
        }
    }

    private func destroyConverter() {
        if let converter = audioConverter {
            AudioConverterDispose(converter)
            audioConverter = nil
        }
    }

    /// Wraps raw ISO 14496-3 AudioSpecificConfig bytes inside an `esds` descriptor for macOS AudioToolbox AAC decoding.
    public static func wrapAudioSpecificConfigInESDS(_ asc: Data) -> Data {
        var esds = Data()
        let ascCount = UInt8(min(asc.count, 127))
        // ES_Descriptor tag 0x03
        esds.append(0x03)
        esds.append(contentsOf: [0x80, 0x80, 0x80, 23 + ascCount])
        esds.append(contentsOf: [0x00, 0x01, 0x00]) // ES_ID + flags
        // DecoderConfigDescriptor tag 0x04
        esds.append(0x04)
        esds.append(contentsOf: [0x80, 0x80, 0x80, 15 + ascCount])
        esds.append(0x40) // MPEG-4 Audio
        esds.append(0x15) // AudioStream
        esds.append(contentsOf: [0x00, 0x00, 0x00]) // bufferSizeDB
        esds.append(contentsOf: [0x00, 0x02, 0x00, 0x00]) // maxBitrate
        esds.append(contentsOf: [0x00, 0x02, 0x00, 0x00]) // avgBitrate
        // DecoderSpecificInfo tag 0x05
        esds.append(0x05)
        esds.append(contentsOf: [0x80, 0x80, 0x80, ascCount])
        esds.append(asc.prefix(Int(ascCount)))
        // SLConfigDescriptor tag 0x06
        esds.append(contentsOf: [0x06, 0x80, 0x80, 0x80, 0x01, 0x02])
        return esds
    }
}
