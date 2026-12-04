import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputICNS.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = s * 0.22
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

    cg.saveGState()
    cardPath.addClip()
    let colors = [
        NSColor(calibratedRed: 0.05, green: 0.14, blue: 0.28, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.04, green: 0.42, blue: 0.85, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.12, green: 0.72, blue: 0.56, alpha: 1.0).cgColor,
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.58, 1.0])!
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )
    cg.restoreGState()

    NSColor.white.withAlphaComponent(0.22).setStroke()
    cardPath.lineWidth = max(1.0, s * 0.015)
    cardPath.stroke()

    let phoneW = s * 0.34
    let phoneH = s * 0.58
    let phoneRect = CGRect(
        x: (s - phoneW) * 0.5,
        y: (s - phoneH) * 0.5,
        width: phoneW,
        height: phoneH
    )
    let phoneOuter = NSBezierPath(roundedRect: phoneRect, xRadius: s * 0.05, yRadius: s * 0.05)
    NSColor.white.withAlphaComponent(0.95).setFill()
    phoneOuter.fill()

    let screenRect = phoneRect.insetBy(dx: s * 0.032, dy: s * 0.055)
    let screenPath = NSBezierPath(roundedRect: screenRect, xRadius: s * 0.025, yRadius: s * 0.025)
    NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.18, alpha: 1.0).setFill()
    screenPath.fill()

    NSColor(calibratedRed: 0.24, green: 0.86, blue: 0.62, alpha: 0.95).setStroke()
    for idx in 0..<2 {
        let waveRadius = s * (0.06 + CGFloat(idx) * 0.045)
        let arc = NSBezierPath()
        arc.appendArc(
            withCenter: CGPoint(x: s * 0.5, y: s * 0.5),
            radius: waveRadius,
            startAngle: 40,
            endAngle: 140
        )
        arc.lineWidth = max(1.5, s * 0.022)
        arc.lineCapStyle = .round
        arc.stroke()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// Standard PNG-backed Apple ICNS chunks
let chunksSpec: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512),
]

var chunksData = Data()
for (osType, px) in chunksSpec {
    let png = renderIcon(size: px)
    let chunkLength = UInt32(8 + png.count).bigEndian
    chunksData.append(contentsOf: osType.utf8)
    withUnsafeBytes(of: chunkLength) { chunksData.append(contentsOf: $0) }
    chunksData.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
let totalLength = UInt32(8 + chunksData.count).bigEndian
withUnsafeBytes(of: totalLength) { icns.append(contentsOf: $0) }
icns.append(chunksData)

try icns.write(to: outputICNS, options: .atomic)
