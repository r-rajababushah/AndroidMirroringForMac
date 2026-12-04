import CoreMedia
import CoreVideo
import Foundation
import MirroringCore
import VideoToolbox

public struct DecodedVideoFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let presentationTimeUs: UInt64
    public let width: Int
    public let height: Int
    public let isHardwareAccelerated: Bool
    public let decodeDurationMs: Double
}

/// Hardware-accelerated VideoToolbox H.264/HEVC decoder with automatic software fallback and error recovery.
public final class VideoToolboxDecoder: @unchecked Sendable {
    private let codec: VideoCodecType
    private let preferHardwareAcceleration: Bool
    private let allowSoftwareFallback: Bool

    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var usingHardwareSession: Bool = false

    private var cachedVPS: Data?
    private var cachedSPS: Data?
    private var cachedPPS: Data?

    public var onDecodedFrame: (@Sendable (DecodedVideoFrame) -> Void)?
    public var onRequestKeyframeReset: (@Sendable () -> Void)?

    private var consecutiveDecodeErrors = 0

    public init(
        codec: VideoCodecType,
        preferHardwareAcceleration: Bool = true,
        allowSoftwareFallback: Bool = true
    ) {
        self.codec = codec
        self.preferHardwareAcceleration = preferHardwareAcceleration
        self.allowSoftwareFallback = allowSoftwareFallback
    }

    deinit {
        invalidate()
    }

    public func invalidate() {
        if let session = decompressionSession {
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            VTDecompressionSessionInvalidate(session)
            decompressionSession = nil
        }
        formatDescription = nil
    }

    public func decodePacket(_ annexBData: Data, ptsUs: UInt64, isConfig: Bool) throws {
        let nalus = AnnexBParser.splitNALUs(annexBData)
        guard !nalus.isEmpty else { return }

        let extracted = AnnexBParser.extractParameterSets(from: nalus, codec: codec)

        var paramSetsChanged = false
        if let vps = extracted.vps.last, vps != cachedVPS {
            cachedVPS = vps
            paramSetsChanged = true
        }
        if let sps = extracted.sps.last, sps != cachedSPS {
            cachedSPS = sps
            paramSetsChanged = true
        }
        if let pps = extracted.pps.last, pps != cachedPPS {
            cachedPPS = pps
            paramSetsChanged = true
        }

        if paramSetsChanged || (isConfig && decompressionSession == nil) {
            try rebuildFormatAndSession()
        }

        guard !extracted.vclNALUs.isEmpty else {
            return
        }

        guard let formatDescription, let session = decompressionSession else {
            // Parameter sets not received yet — request a keyframe/config reset from server.
            onRequestKeyframeReset?()
            return
        }

        let avccData = AnnexBParser.encodeLengthPrefixedAVCC(extracted.vclNALUs)
        guard !avccData.isEmpty else { return }

        var blockBuffer: CMBlockBuffer?
        let blockStatus = avccData.withUnsafeBytes { rawPtr -> OSStatus in
            guard let base = rawPtr.baseAddress else { return kCMBlockBufferBadLengthParameterErr }
            var created: CMBlockBuffer?
            let allocStatus = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: avccData.count,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: avccData.count,
                flags: 0,
                blockBufferOut: &created
            )
            guard allocStatus == kCMBlockBufferNoErr, let block = created else {
                return allocStatus
            }
            let replaceStatus = CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: avccData.count
            )
            blockBuffer = block
            return replaceStatus
        }

        guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else {
            throw MirroringError.videoDecoderFailure(reason: "CMBlockBuffer creation failed (\(blockStatus))")
        }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: CMTimeValue(ptsUs), timescale: 1_000_000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = avccData.count
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )

        guard sampleStatus == noErr, let sampleBuffer else {
            throw MirroringError.videoDecoderFailure(reason: "CMSampleBufferCreateReady failed (\(sampleStatus))")
        }

        let decodeStart = CFAbsoluteTimeGetCurrent()
        var infoFlags = VTDecodeInfoFlags()
        let callbackBox = DecodeCallbackContext(
            ptsUs: ptsUs,
            decodeStart: decodeStart,
            isHardware: usingHardwareSession,
            onFrame: onDecodedFrame
        )
        let retainedBox = Unmanaged.passRetained(callbackBox).toOpaque()

        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            frameRefcon: retainedBox,
            infoFlagsOut: &infoFlags
        )

        if decodeStatus != noErr {
            Unmanaged<DecodeCallbackContext>.fromOpaque(retainedBox).release()
            consecutiveDecodeErrors += 1
            if usingHardwareSession && allowSoftwareFallback {
                try createSession(useHardware: false)
            } else if consecutiveDecodeErrors >= 3 {
                consecutiveDecodeErrors = 0
                onRequestKeyframeReset?()
            }
            throw MirroringError.videoDecoderFailure(reason: "VTDecompressionSessionDecodeFrame status \(decodeStatus)")
        } else {
            consecutiveDecodeErrors = 0
        }
    }

    private func rebuildFormatAndSession() throws {
        var newDesc: CMVideoFormatDescription?
        switch codec {
        case .h264:
            guard let sps = cachedSPS, let pps = cachedPPS else { return }
            let status = sps.withUnsafeBytes { spsPtr in
                pps.withUnsafeBytes { ppsPtr in
                    var pointers: [UnsafePointer<UInt8>] = [
                        spsPtr.bindMemory(to: UInt8.self).baseAddress!,
                        ppsPtr.bindMemory(to: UInt8.self).baseAddress!,
                    ]
                    var sizes: [Int] = [sps.count, pps.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: 2,
                        parameterSetPointers: &pointers,
                        parameterSetSizes: &sizes,
                        nalUnitHeaderLength: 4,
                        formatDescriptionOut: &newDesc
                    )
                }
            }
            guard status == noErr, let desc = newDesc else {
                throw MirroringError.videoDecoderFailure(reason: "Failed to build H.264 format description (\(status))")
            }
            self.formatDescription = desc

        case .h265:
            guard let vps = cachedVPS, let sps = cachedSPS, let pps = cachedPPS else { return }
            let status = vps.withUnsafeBytes { vpsPtr in
                sps.withUnsafeBytes { spsPtr in
                    pps.withUnsafeBytes { ppsPtr in
                        var pointers: [UnsafePointer<UInt8>] = [
                            vpsPtr.bindMemory(to: UInt8.self).baseAddress!,
                            spsPtr.bindMemory(to: UInt8.self).baseAddress!,
                            ppsPtr.bindMemory(to: UInt8.self).baseAddress!,
                        ]
                        var sizes: [Int] = [vps.count, sps.count, pps.count]
                        return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 3,
                            parameterSetPointers: &pointers,
                            parameterSetSizes: &sizes,
                            nalUnitHeaderLength: 4,
                            extensions: nil,
                            formatDescriptionOut: &newDesc
                        )
                    }
                }
            }
            guard status == noErr, let desc = newDesc else {
                throw MirroringError.videoDecoderFailure(reason: "Failed to build HEVC format description (\(status))")
            }
            self.formatDescription = desc
        }

        do {
            try createSession(useHardware: preferHardwareAcceleration)
        } catch {
            if preferHardwareAcceleration && allowSoftwareFallback {
                try createSession(useHardware: false)
            } else {
                throw error
            }
        }
    }

    private func createSession(useHardware: Bool) throws {
        guard let formatDescription else { return }
        if let existing = decompressionSession {
            VTDecompressionSessionInvalidate(existing)
            decompressionSession = nil
        }

        let decoderSpec: [String: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: useHardware,
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String: false,
        ]
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]

        var callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: videoToolboxOutputCallback,
            decompressionOutputRefCon: nil
        )

        var newSession: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: decoderSpec as CFDictionary,
            imageBufferAttributes: pixelBufferAttributes as CFDictionary,
            outputCallback: &callbackRecord,
            decompressionSessionOut: &newSession
        )
        guard status == noErr, let newSession else {
            throw MirroringError.videoDecoderFailure(reason: "VTDecompressionSessionCreate failed (\(status))")
        }
        VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)

        let hwPtr = UnsafeMutablePointer<CFBoolean?>.allocate(capacity: 1)
        hwPtr.initialize(to: nil)
        defer {
            hwPtr.deinitialize(count: 1)
            hwPtr.deallocate()
        }
        VTSessionCopyProperty(
            newSession,
            key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
            allocator: kCFAllocatorDefault,
            valueOut: UnsafeMutableRawPointer(hwPtr)
        )
        let hwUsed = hwPtr.pointee
        self.usingHardwareSession = (hwUsed == kCFBooleanTrue) || useHardware
        self.decompressionSession = newSession
    }
}

private final class DecodeCallbackContext: @unchecked Sendable {
    let ptsUs: UInt64
    let decodeStart: CFAbsoluteTime
    let isHardware: Bool
    let onFrame: (@Sendable (DecodedVideoFrame) -> Void)?

    init(ptsUs: UInt64, decodeStart: CFAbsoluteTime, isHardware: Bool, onFrame: (@Sendable (DecodedVideoFrame) -> Void)?) {
        self.ptsUs = ptsUs
        self.decodeStart = decodeStart
        self.isHardware = isHardware
        self.onFrame = onFrame
    }
}

private let videoToolboxOutputCallback: VTDecompressionOutputCallback = { _, sourceFrameRefCon, status, _, imageBuffer, _, _ in
    guard let refCon = sourceFrameRefCon else { return }
    let ctx = Unmanaged<DecodeCallbackContext>.fromOpaque(refCon).takeRetainedValue()
    guard status == noErr, let pixelBuffer = imageBuffer else { return }
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - ctx.decodeStart) * 1000.0
    let frame = DecodedVideoFrame(
        pixelBuffer: pixelBuffer,
        presentationTimeUs: ctx.ptsUs,
        width: CVPixelBufferGetWidth(pixelBuffer),
        height: CVPixelBufferGetHeight(pixelBuffer),
        isHardwareAccelerated: ctx.isHardware,
        decodeDurationMs: elapsedMs
    )
    ctx.onFrame?(frame)
}
