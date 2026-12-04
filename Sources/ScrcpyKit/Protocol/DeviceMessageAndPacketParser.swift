import Foundation
import MirroringCore

public enum ScrcpyDeviceMessage: Sendable, Equatable {
    case clipboard(String)
    case ackClipboard(sequence: UInt64)
    case uhidOutput(id: UInt16, data: Data)
}

/// Incremental validator/deserializer for `DeviceMessage` frames from `scrcpy-server` v5.0.1.
public enum DeviceMessageParser {
    public enum ParseResult: Equatable, Sendable {
        case needMoreBytes
        case message(ScrcpyDeviceMessage, bytesConsumed: Int)
    }

    public static func parse(from buffer: Data) throws -> ParseResult {
        guard !buffer.isEmpty else { return .needMoreBytes }
        let rawType = buffer[buffer.startIndex]
        guard let type = DeviceMessageType(rawValue: rawType) else {
            throw MirroringError.protocolMismatch(expected: "DeviceMessage type 0..2", actual: "type \(rawType)")
        }

        switch type {
        case .clipboard:
            guard buffer.count >= 5 else { return .needMoreBytes }
            let len = Int(buffer.readBigEndianUInt32(at: buffer.startIndex + 1))
            guard len <= ScrcpyWireConstants.deviceClipboardMaxLength else {
                throw MirroringError.protocolMismatch(
                    expected: "<= \(ScrcpyWireConstants.deviceClipboardMaxLength)",
                    actual: "\(len)"
                )
            }
            let total = 5 + len
            guard buffer.count >= total else { return .needMoreBytes }
            let payload = buffer.subdata(in: (buffer.startIndex + 5)..<(buffer.startIndex + total))
            let text = String(data: payload, encoding: .utf8) ?? ""
            return .message(.clipboard(text), bytesConsumed: total)

        case .ackClipboard:
            guard buffer.count >= 9 else { return .needMoreBytes }
            let sequence = buffer.readBigEndianUInt64(at: buffer.startIndex + 1)
            return .message(.ackClipboard(sequence: sequence), bytesConsumed: 9)

        case .uhidOutput:
            guard buffer.count >= 5 else { return .needMoreBytes }
            let id = buffer.readBigEndianUInt16(at: buffer.startIndex + 1)
            let len = Int(buffer.readBigEndianUInt16(at: buffer.startIndex + 3))
            let total = 5 + len
            guard buffer.count >= total else { return .needMoreBytes }
            let payload = buffer.subdata(in: (buffer.startIndex + 5)..<(buffer.startIndex + total))
            return .message(.uhidOutput(id: id, data: payload), bytesConsumed: total)
        }
    }
}

public enum ScrcpyPacketHeader: Equatable, Sendable {
    case session(width: Int, height: Int, clientResized: Bool)
    case media(ptsUs: UInt64, isConfig: Bool, isKeyFrame: Bool, packetSize: Int)

    public static func parse(_ header: Data) throws -> ScrcpyPacketHeader {
        guard header.count == ScrcpyWireConstants.packetHeaderSize else {
            throw MirroringError.protocolMismatch(expected: "12-byte header", actual: "\(header.count) bytes")
        }
        let base = header.startIndex
        if (header[base] & 0x80) != 0 {
            let clientResized = (header[base + 3] & 0x01) != 0
            let width = Int(header.readBigEndianUInt32(at: base + 4))
            let height = Int(header.readBigEndianUInt32(at: base + 8))
            return .session(width: width, height: height, clientResized: clientResized)
        } else {
            let ptsAndFlags = header.readBigEndianUInt64(at: base)
            let isConfig = (ptsAndFlags & ScrcpyWireConstants.packetFlagConfig) != 0
            let isKeyFrame = (ptsAndFlags & ScrcpyWireConstants.packetFlagKeyFrame) != 0
            let ptsUs = isConfig ? 0 : (ptsAndFlags & ScrcpyWireConstants.packetPTSMask)
            let size = Int(header.readBigEndianUInt32(at: base + 8))
            guard size > 0, size <= 64 * 1024 * 1024 else {
                throw MirroringError.protocolMismatch(expected: "1..64MB packet size", actual: "\(size)")
            }
            return .media(ptsUs: ptsUs, isConfig: isConfig, isKeyFrame: isKeyFrame, packetSize: size)
        }
    }
}
