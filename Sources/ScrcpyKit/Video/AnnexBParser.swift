import Foundation
import MirroringCore

/// Parses Annex-B H.264 and H.265 byte streams into discrete NAL units and builds 4-byte length-prefixed AVCC/HVCC payloads.
public enum AnnexBParser {
    /// Splits an Annex-B buffer (`00 00 01` or `00 00 00 01` start codes) into individual NALU slices without start codes.
    public static func splitNALUs(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        let count = bytes.count
        var nalus: [Data] = []
        var i = 0
        var currentStart: Int?

        while i < count {
            var startCodeLen = 0
            if i + 3 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                startCodeLen = 4
            } else if i + 2 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                startCodeLen = 3
            }

            if startCodeLen > 0 {
                if let start = currentStart, start < i {
                    nalus.append(Data(bytes[start..<i]))
                }
                i += startCodeLen
                currentStart = i
            } else {
                i += 1
            }
        }

        if let start = currentStart, start < count {
            nalus.append(Data(bytes[start..<count]))
        } else if nalus.isEmpty && !data.isEmpty {
            // Raw single NALU without start code
            nalus.append(data)
        }
        return nalus
    }

    public static func extractParameterSets(
        from nalus: [Data],
        codec: VideoCodecType
    ) -> (vps: [Data], sps: [Data], pps: [Data], vclNALUs: [Data]) {
        var vps: [Data] = []
        var sps: [Data] = []
        var pps: [Data] = []
        var vcl: [Data] = []

        for nalu in nalus where !nalu.isEmpty {
            let firstByte = nalu[nalu.startIndex]
            switch codec {
            case .h264:
                let nalType = firstByte & 0x1F
                if nalType == 7 {
                    sps.append(nalu)
                } else if nalType == 8 {
                    pps.append(nalu)
                } else {
                    vcl.append(nalu)
                }
            case .h265:
                let nalType = (firstByte >> 1) & 0x3F
                if nalType == 32 {
                    vps.append(nalu)
                } else if nalType == 33 {
                    sps.append(nalu)
                } else if nalType == 34 {
                    pps.append(nalu)
                } else {
                    vcl.append(nalu)
                }
            }
        }
        return (vps, sps, pps, vcl)
    }

    /// Converts NALUs to 4-byte big-endian length-prefixed AVCC/HVCC format for VideoToolbox.
    public static func encodeLengthPrefixedAVCC(_ nalus: [Data]) -> Data {
        var totalSize = 0
        for nalu in nalus {
            totalSize += 4 + nalu.count
        }
        var out = Data(capacity: totalSize)
        for nalu in nalus where !nalu.isEmpty {
            var lengthBE = UInt32(nalu.count).bigEndian
            withUnsafeBytes(of: &lengthBE) { out.append(contentsOf: $0) }
            out.append(nalu)
        }
        return out
    }
}
