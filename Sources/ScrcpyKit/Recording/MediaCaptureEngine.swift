import AppKit
@preconcurrency import AVFoundation
@preconcurrency import CoreImage
@preconcurrency import CoreVideo
import Foundation
import MirroringCore

/// Captures PNG screenshots from live decoded CVPixelBuffers and records MP4 video (+ optional forwarded audio) via AVAssetWriter.
public enum ScreenshotCapture {
    public static func renderPNGData(from pixelBuffer: CVPixelBuffer) throws -> Data {
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
            throw MirroringError.videoDecoderFailure(reason: "Failed to create CGImage for screenshot")
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw MirroringError.videoDecoderFailure(reason: "Failed to encode PNG screenshot")
        }
        return png
    }

    public static func saveScreenshot(
        from pixelBuffer: CVPixelBuffer,
        deviceName: String,
        directoryPath: String,
        copyToClipboard: Bool = true
    ) throws -> URL {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let safePrefix = (try? PathValidator.sanitizeFilename(deviceName.replacingOccurrences(of: " ", with: "_"))) ?? "Android"
        let filename = "\(safePrefix)_\(formatter.string(from: Date())).png"
        let destURL = try PathValidator.safeLocalDestinationURL(forRemoteFilename: filename, inDirectory: dirURL)

        let png = try renderPNGData(from: pixelBuffer)
        try png.write(to: destURL, options: .atomic)

        if copyToClipboard {
            DispatchQueue.main.async {
                if let image = NSImage(data: png) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                }
            }
        }
        return destURL
    }
}

public final class MP4ScreenRecorder: @unchecked Sendable {
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let writeQueue = DispatchQueue(label: "com.androidmirroring.recorder", qos: .utility)

    public let outputURL: URL
    private var sessionStarted = false
    private var firstTimestampUs: UInt64?
    private var isStopped = false

    public init(
        outputDirectoryPath: String,
        deviceName: String,
        width: Int,
        height: Int,
        bitrateBps: Int,
        includeAudio: Bool
    ) throws {
        let dirURL = URL(fileURLWithPath: outputDirectoryPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let safePrefix = (try? PathValidator.sanitizeFilename(deviceName.replacingOccurrences(of: " ", with: "_"))) ?? "Android"
        let filename = "\(safePrefix)_Recording_\(formatter.string(from: Date())).mp4"
        let url = try PathValidator.safeLocalDestinationURL(forRemoteFilename: filename, inDirectory: dirURL)
        self.outputURL = url

        self.writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: max(2, width - (width % 2)),
            AVVideoHeightKey: max(2, height - (height % 2)),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrateBps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vInput, sourcePixelBufferAttributes: attrs)
        guard writer.canAdd(vInput) else {
            throw MirroringError.videoDecoderFailure(reason: "Cannot add video input to MP4 recorder")
        }
        writer.add(vInput)
        self.videoInput = vInput
        self.pixelBufferAdaptor = adaptor

        if includeAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            if writer.canAdd(aInput) {
                writer.add(aInput)
                self.audioInput = aInput
            } else {
                self.audioInput = nil
            }
        } else {
            self.audioInput = nil
        }

        guard writer.startWriting() else {
            throw writer.error ?? MirroringError.videoDecoderFailure(reason: "AVAssetWriter failed to start writing")
        }
    }

    public func appendVideoFrame(_ pixelBuffer: CVPixelBuffer, ptsUs: UInt64) {
        final class BufferBox: @unchecked Sendable {
            let buffer: CVPixelBuffer
            init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
        }
        let box = BufferBox(pixelBuffer)
        writeQueue.async { [weak self] in
            guard let self, !self.isStopped, self.writer.status == .writing else { return }
            let startUs: UInt64
            if let existing = self.firstTimestampUs {
                startUs = existing
            } else {
                self.firstTimestampUs = ptsUs
                startUs = ptsUs
                self.writer.startSession(atSourceTime: .zero)
                self.sessionStarted = true
            }
            let relativeUs = ptsUs >= startUs ? (ptsUs - startUs) : 0
            let time = CMTime(value: CMTimeValue(relativeUs), timescale: 1_000_000)
            if self.videoInput.isReadyForMoreMediaData {
                self.pixelBufferAdaptor.append(box.buffer, withPresentationTime: time)
            }
        }
    }

    public func appendAudioBuffer(_ buffer: AVAudioPCMBuffer, ptsUs: UInt64) {
        writeQueue.async { [weak self] in
            guard let self, !self.isStopped, self.sessionStarted,
                  let aInput = self.audioInput, aInput.isReadyForMoreMediaData,
                  let startUs = self.firstTimestampUs else { return }
            let relativeUs = ptsUs >= startUs ? (ptsUs - startUs) : 0
            let pts = CMTime(value: CMTimeValue(relativeUs), timescale: 1_000_000)
            if let sampleBuffer = Self.makeAudioSampleBuffer(from: buffer, pts: pts) {
                aInput.append(sampleBuffer)
            }
        }
    }

    public func finish() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            writeQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: MirroringError.cancelled)
                    return
                }
                if self.isStopped {
                    continuation.resume(returning: self.outputURL)
                    return
                }
                self.isStopped = true
                self.videoInput.markAsFinished()
                self.audioInput?.markAsFinished()
                self.writer.finishWriting {
                    if let err = self.writer.error {
                        continuation.resume(throwing: err)
                    } else {
                        continuation.resume(returning: self.outputURL)
                    }
                }
            }
        }
    }

    private static func makeAudioSampleBuffer(from pcmBuffer: AVAudioPCMBuffer, pts: CMTime) -> CMSampleBuffer? {
        let frameCount = CMItemCount(pcmBuffer.frameLength)
        guard frameCount > 0 else { return nil }
        var asbd = pcmBuffer.format.streamDescription.pointee
        var formatDesc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return nil
        }

        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 0,
            sampleTimingArray: nil,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            return nil
        }
        guard CMSampleBufferSetDataBufferFromAudioBufferList(
            sampleBuffer,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: pcmBuffer.audioBufferList
        ) == noErr else {
            return nil
        }
        return sampleBuffer
    }
}
