import CoreGraphics
import Foundation

/// Pure coordinate mapper converting macOS view coordinates (bottom-left origin)
/// into Android device pixel coordinates (top-left origin) across resizes and orientation changes.
public enum CoordinateMapper {
    public static func aspectFitRect(viewSize: CGSize, videoSize: CGSize) -> CGRect {
        guard viewSize.width > 0, viewSize.height > 0, videoSize.width > 0, videoSize.height > 0 else {
            return CGRect(origin: .zero, size: viewSize)
        }
        let viewAR = viewSize.width / viewSize.height
        let videoAR = videoSize.width / videoSize.height
        if viewAR > videoAR {
            let w = viewSize.height * videoAR
            return CGRect(x: (viewSize.width - w) * 0.5, y: 0, width: w, height: viewSize.height)
        } else {
            let h = viewSize.width / videoAR
            return CGRect(x: 0, y: (viewSize.height - h) * 0.5, width: viewSize.width, height: h)
        }
    }

    public static func mapViewPointToDevice(
        viewPoint: CGPoint,
        viewSize: CGSize,
        videoSize: CGSize
    ) -> ScrcpyPosition? {
        guard videoSize.width >= 1, videoSize.height >= 1 else { return nil }
        let fit = aspectFitRect(viewSize: viewSize, videoSize: videoSize)
        guard fit.width > 0, fit.height > 0 else { return nil }

        let normX = (viewPoint.x - fit.minX) / fit.width
        let normYTopLeft = 1.0 - ((viewPoint.y - fit.minY) / fit.height)

        let clampedX = min(max(normX, 0.0), 1.0)
        let clampedY = min(max(normYTopLeft, 0.0), 1.0)

        let devW = Int(videoSize.width.rounded())
        let devH = Int(videoSize.height.rounded())
        let px = Int32(min(max((clampedX * Double(devW)).rounded(), 0), Double(max(0, devW - 1))))
        let py = Int32(min(max((clampedY * Double(devH)).rounded(), 0), Double(max(0, devH - 1))))

        return ScrcpyPosition(
            x: px,
            y: py,
            screenWidth: UInt16(clamping: devW),
            screenHeight: UInt16(clamping: devH)
        )
    }
}
