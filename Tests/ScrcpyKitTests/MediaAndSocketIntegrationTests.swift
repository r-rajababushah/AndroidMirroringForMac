@testable import ADBKit
import CoreMedia
import CoreVideo
import Foundation
@testable import MirroringCore
@testable import ScrcpyKit
import Testing
import VideoToolbox

@Suite("Media Pipeline, Loopback Socket & App Parser Tests")
struct MediaAndSocketIntegrationTests {
    @Test("AnnexBParser splits NALUs and builds length-prefixed AVCC")
    func annexBParsingAndAVCC() {
        let sample = Data([
            0x00, 0x00, 0x00, 0x01, 0x67, 0x42, 0x00, 0x1E, // SPS
            0x00, 0x00, 0x01, 0x68, 0xCE, 0x3C, 0x80,       // PPS
            0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84,       // IDR
        ])
        let nalus = AnnexBParser.splitNALUs(sample)
        #expect(nalus.count == 3)

        let extracted = AnnexBParser.extractParameterSets(from: nalus, codec: .h264)
        #expect(extracted.sps.count == 1)
        #expect(extracted.pps.count == 1)
        #expect(extracted.vclNALUs.count == 1)

        let avcc = AnnexBParser.encodeLengthPrefixedAVCC(extracted.vclNALUs)
        #expect([UInt8](avcc) == [0x00, 0x00, 0x00, 0x03, 0x65, 0x88, 0x84])
    }

    @Test("AndroidAppService parses scrcpy --list-apps output")
    func parseScrcpyAppList() {
        let sample = """
        [server] INFO: Device: [Google] google Pixel 8 (Android 15)
        List of apps:
         * Settings                       com.android.settings
         - WhatsApp                       com.whatsapp
         - VeryLongApplicationNameThatWrapsOntoTheNextLine
                                          com.example.wrapped
        """
        let apps = AndroidAppService.parseAppListOutput(sample)
        #expect(apps.count == 3)
        #expect(apps[0].isSystem == true)
        #expect(apps[0].packageName == "com.android.settings")
        #expect(apps[1].appName == "WhatsApp")
        #expect(apps[1].isSystem == false)
        #expect(apps[2].packageName == "com.example.wrapped")
    }

    @Test("AudioStreamEngine processes raw PCM packets and builds ESDS")
    func audioRawAndESDS() throws {
        let engine = AudioStreamEngine()
        let esds = AudioStreamEngine.wrapAudioSpecificConfigInESDS(Data([0x11, 0x90]))
        #expect(esds.count > 20)
        #expect(esds.first == 0x03)

        // Test raw PCM conversion path cleanly without hardware speaker blocking
        let pcm = Data(repeating: 0x01, count: 4096)
        try engine.processPacket(pcm, ptsUs: 1000, isConfig: false)
    }

    @Test("VideoToolbox H.264 encode -> decode -> PNG screenshot & MP4 recording integration")
    func videoToolboxEncodeDecodeCaptureIntegration() async throws {
        // 1. Create a 128x128 NV12 CVPixelBuffer
        var maybePixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: 128,
            kCVPixelBufferHeightKey as String: 128,
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, 128, 128, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &maybePixelBuffer)
        let inputBuffer = try #require(maybePixelBuffer)

        // 2. Encode synthetic frame to Annex-B using VideoToolbox VTCompressionSession
        let annexBPackets = try Self.encodeSingleFrameToAnnexB(pixelBuffer: inputBuffer)
        #expect(!annexBPackets.configAnnexB.isEmpty)
        #expect(!annexBPackets.idrAnnexB.isEmpty)

        // 3. Feed into our VideoToolboxDecoder
        let decoder = VideoToolboxDecoder(codec: .h264, preferHardwareAcceleration: false, allowSoftwareFallback: true)
        final class FrameHolder: @unchecked Sendable {
            var frame: DecodedVideoFrame?
        }
        let holder = FrameHolder()
        decoder.onDecodedFrame = { frame in
            holder.frame = frame
        }

        try decoder.decodePacket(annexBPackets.configAnnexB, ptsUs: 0, isConfig: true)
        try decoder.decodePacket(annexBPackets.idrAnnexB, ptsUs: 33_333, isConfig: false)
        decoder.invalidate()

        let decoded = try #require(holder.frame)
        #expect(decoded.width == 128)
        #expect(decoded.height == 128)

        // 4. Verify PNG Screenshot generation
        let pngData = try ScreenshotCapture.renderPNGData(from: decoded.pixelBuffer)
        #expect(pngData.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))

        // 5. Verify MP4ScreenRecorder writes a valid MP4 file
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AMTestRec-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = try MP4ScreenRecorder(
            outputDirectoryPath: tempDir.path,
            deviceName: "TestPhone",
            width: 128,
            height: 128,
            bitrateBps: 500_000,
            includeAudio: false
        )
        recorder.appendVideoFrame(decoded.pixelBuffer, ptsUs: 0)
        recorder.appendVideoFrame(decoded.pixelBuffer, ptsUs: 33_333)
        let mp4URL = try await recorder.finish()
        let mp4Size = (try? FileManager.default.attributesOfItem(atPath: mp4URL.path)[.size] as? Int) ?? 0
        #expect(mp4Size > 100)
    }

    @Test("Loopback scrcpy v5.0.1 socket demux + 30-frame VideoToolbox decode latency benchmark")
    func loopbackScrcpySocketAndDecodeBenchmark() throws {
        var maybePixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: 320,
            kCVPixelBufferHeightKey as String: 240,
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &maybePixelBuffer)
        let inputBuffer = try #require(maybePixelBuffer)
        let encoded = try Self.encodeSingleFrameToAnnexB(pixelBuffer: inputBuffer, width: 320, height: 240)

        let listener = try BSDTCPListener()
        defer { listener.close() }

        let serverThreadDone = DispatchSemaphore(value: 0)
        let port = listener.port

        DispatchQueue.global(qos: .userInitiated).async {
            if let serverSide = try? listener.accept(timeoutSeconds: 4.0) {
                // 1. Send 64-byte device name
                var nameBuf = Data("LoopbackPixel".utf8)
                nameBuf.append(Data(count: 64 - nameBuf.count))
                try? serverSide.writeAll(nameBuf)

                // 2. Send codec ID "h264"
                var codecBuf = Data()
                codecBuf.appendBigEndian(VideoCodecType.h264.fourCC)
                try? serverSide.writeAll(codecBuf)

                // 3. Send 12-byte session packet (320x240)
                var sessionHdr = Data()
                sessionHdr.appendBigEndian(UInt32(0x8000_0000))
                sessionHdr.appendBigEndian(UInt32(320))
                sessionHdr.appendBigEndian(UInt32(240))
                try? serverSide.writeAll(sessionHdr)

                // 4. Send config packet
                var cfgHdr = Data()
                cfgHdr.appendBigEndian(ScrcpyWireConstants.packetFlagConfig)
                cfgHdr.appendBigEndian(UInt32(encoded.configAnnexB.count))
                try? serverSide.writeAll(cfgHdr)
                try? serverSide.writeAll(encoded.configAnnexB)

                // 5. Send 30 IDR packets
                for i in 0..<30 {
                    var frmHdr = Data()
                    let ptsUs = UInt64(i * 16_666)
                    frmHdr.appendBigEndian(ScrcpyWireConstants.packetFlagKeyFrame | ptsUs)
                    frmHdr.appendBigEndian(UInt32(encoded.idrAnnexB.count))
                    try? serverSide.writeAll(frmHdr)
                    try? serverSide.writeAll(encoded.idrAnnexB)
                }
                serverSide.close()
            }
            serverThreadDone.signal()
        }

        let clientSocket = try BSDSocket.connectLoopback(port: port, timeoutSeconds: 4.0)
        defer { clientSocket.close() }

        let nameData = try clientSocket.readExact(ScrcpyWireConstants.deviceNameFieldLength)
        let deviceName = String(bytes: nameData.prefix(while: { $0 != 0 }), encoding: .utf8)
        #expect(deviceName == "LoopbackPixel")

        let codecID = try clientSocket.readExact(4).readBigEndianUInt32(at: 0)
        #expect(codecID == VideoCodecType.h264.fourCC)

        let sessionParsed = try ScrcpyPacketHeader.parse(try clientSocket.readExact(12))
        #expect(sessionParsed == .session(width: 320, height: 240, clientResized: false))

        let decoder = VideoToolboxDecoder(codec: .h264, preferHardwareAcceleration: true, allowSoftwareFallback: true)
        final class Counter: @unchecked Sendable {
            var count = 0
            var totalLatencyMs = 0.0
        }
        let counter = Counter()
        decoder.onDecodedFrame = { frame in
            counter.count += 1
            counter.totalLatencyMs += frame.decodeDurationMs
        }

        let benchStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<31 {
            let hdr = try ScrcpyPacketHeader.parse(try clientSocket.readExact(12))
            if case let .media(ptsUs, isConfig, _, size) = hdr {
                let payload = try clientSocket.readExact(size)
                try decoder.decodePacket(payload, ptsUs: ptsUs, isConfig: isConfig)
            }
        }
        decoder.invalidate()
        let totalWallMs = (CFAbsoluteTimeGetCurrent() - benchStart) * 1000.0
        serverThreadDone.wait()

        #expect(counter.count == 30)
        let avgDecodeMs = counter.totalLatencyMs / Double(max(1, counter.count))
        print(String(format: "[BENCHMARK] Loopback 30 frames (320x240 H.264): total=%.2fms, avgDecode=%.3fms/frame", totalWallMs, avgDecodeMs))
        #expect(avgDecodeMs < 50.0)
    }

    private static func encodeSingleFrameToAnnexB(pixelBuffer: CVPixelBuffer, width: Int32 = 128, height: Int32 = 128) throws -> (configAnnexB: Data, idrAnnexB: Data) {
        final class EncodeCollector: @unchecked Sendable {
            var config = Data()
            var idr = Data()
        }
        let collector = EncodeCollector()
        var sessionOut: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: { outputCallbackRefCon, _, encodeStatus, _, sampleBuffer in
                guard encodeStatus == noErr, let refCon = outputCallbackRefCon, let sampleBuffer else { return }
                let col = Unmanaged<EncodeCollector>.fromOpaque(refCon).takeUnretainedValue()
                if let desc = CMSampleBufferGetFormatDescription(sampleBuffer) {
                    var spsPtr: UnsafePointer<UInt8>?
                    var spsSize = 0
                    var ppsPtr: UnsafePointer<UInt8>?
                    var ppsSize = 0
                    CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, parameterSetIndex: 0, parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                    CMVideoFormatDescriptionGetH264ParameterSetAtIndex(desc, parameterSetIndex: 1, parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                    let startCode = Data([0x00, 0x00, 0x00, 0x01])
                    if let spsPtr, spsSize > 0 {
                        col.config.append(startCode)
                        col.config.append(spsPtr, count: spsSize)
                    }
                    if let ppsPtr, ppsSize > 0 {
                        col.config.append(startCode)
                        col.config.append(ppsPtr, count: ppsSize)
                    }
                }
                if let block = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    var totalLen = 0
                    var dataPtr: UnsafeMutablePointer<CChar>?
                    CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLen, dataPointerOut: &dataPtr)
                    if let dataPtr, totalLen > 4 {
                        let raw = Data(bytes: dataPtr, count: totalLen)
                        var offset = 0
                        while offset + 4 <= raw.count {
                            let naluLen = Int(raw.readBigEndianUInt32(at: offset))
                            offset += 4
                            guard offset + naluLen <= raw.count else { break }
                            col.idr.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
                            col.idr.append(raw.subdata(in: offset..<(offset + naluLen)))
                            offset += naluLen
                        }
                    }
                }
            },
            refcon: Unmanaged.passUnretained(collector).toOpaque(),
            compressionSessionOut: &sessionOut
        )
        guard status == noErr, let session = sessionOut else {
            throw MirroringError.videoDecoderFailure(reason: "VTCompressionSessionCreate failed (\(status))")
        }
        defer { VTCompressionSessionInvalidate(session) }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTCompressionSessionEncodeFrame(session, imageBuffer: pixelBuffer, presentationTimeStamp: .zero, duration: .invalid, frameProperties: nil, sourceFrameRefcon: nil, infoFlagsOut: nil)
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        return (collector.config, collector.idr)
    }
}
