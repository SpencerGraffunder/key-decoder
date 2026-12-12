import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Maps between image pixel coordinates and an image displayed `.fit`-style,
/// optionally panned/zoomed (a focus point in image space sits at the view
/// center at `baseScale * zoom`) and ROTATED about the image center (issue #4
/// "level the key": `rotation` is the KeyLevel angle in radians, y-down space).
/// ALL drawing (Canvas image, mask glow, markers) and ALL drag math goes
/// through this one mapping — the image is rendered into a Canvas at computed
/// coordinates instead of SwiftUI scale/offset transforms, so gesture
/// locations (which live in the plain ZStack space) stay correct under
/// pan/zoom/rotation.
struct ImageFit {
    let imageSize: CGSize
    let viewSize: CGSize
    var zoom: CGFloat = 1
    /// Image-space point placed at the view center; nil = image center.
    var center: CGPoint? = nil
    /// Radians, y-down image space (issue #4 level-key rotation).
    var rotation: CGFloat = 0

    private var cosR: CGFloat { cos(rotation) }
    private var sinR: CGFloat { sin(rotation) }
    private var imageCenter: CGPoint {
        CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
    }

    /// Rotate an image point into rotated space (about the image center).
    func rot(_ p: CGPoint) -> CGPoint {
        let c = imageCenter
        let dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * cosR - dy * sinR, y: c.y + dx * sinR + dy * cosR)
    }

    /// Inverse of `rot`.
    func unrot(_ p: CGPoint) -> CGPoint {
        let c = imageCenter
        let dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * cosR + dy * sinR, y: c.y - dx * sinR + dy * cosR)
    }

    /// Rotated content bounding box.
    var rotatedSize: CGSize {
        let c = abs(cosR), s = abs(sinR)
        return CGSize(
            width: imageSize.width * c + imageSize.height * s,
            height: imageSize.width * s + imageSize.height * c
        )
    }

    var baseScale: CGFloat {
        // Fit on the UNROTATED image box: the level rotation turns the key
        // inside that frame (content is drawn through the same transform),
        // so corner clipping is a normal crop — never a ⅓-scale shrink.
        guard imageSize.width > 0, imageSize.height > 0 else { return 1 }
        return min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

    var scale: CGFloat { baseScale * zoom }

    /// Rotated-space point placed at the view center.
    var focus: CGPoint { center.map(rot) ?? imageCenter }

    var offsetX: CGFloat { viewSize.width / 2 - focus.x * scale }
    var offsetY: CGFloat { viewSize.height / 2 - focus.y * scale }

    func toView(_ point: CGPoint) -> CGPoint {
        let c = imageCenter
        let q = CGPoint(x: point.x - c.x, y: point.y - c.y)
        let r = CGPoint(x: q.x * cosR - q.y * sinR, y: q.x * sinR + q.y * cosR)
        let f = focus
        return CGPoint(x: viewSize.width / 2 + (r.x - (f.x - c.x)) * scale,
                       y: viewSize.height / 2 + (r.y - (f.y - c.y)) * scale)
    }

    func toImage(_ point: CGPoint) -> CGPoint {
        guard scale > 0 else { return .zero }
        let c = imageCenter
        let f = focus
        let rx = (point.x - viewSize.width / 2) / scale + (f.x - c.x)
        let ry = (point.y - viewSize.height / 2) / scale + (f.y - c.y)
        return CGPoint(x: c.x + rx * cosR + ry * sinR, y: c.y - rx * sinR + ry * cosR)
    }

    func clampedToImage(_ point: CGPoint) -> CGPoint {
        let p = toImage(point)
        return CGPoint(
            x: min(max(0, p.x), imageSize.width),
            y: min(max(0, p.y), imageSize.height)
        )
    }

    /// Where should the focus sit after dragging by `translation` (view points),
    /// starting from `startCenter` (image coords). Clamped so the focus stays
    /// inside the image.
    func panTarget(from startCenter: CGPoint, translation: CGSize) -> CGPoint {
        guard scale > 0 else { return startCenter }
        let f = rot(startCenter)
        let moved = unrot(CGPoint(x: f.x - translation.width / scale, y: f.y - translation.height / scale))
        return CGPoint(
            x: min(max(0, moved.x), imageSize.width),
            y: min(max(0, moved.y), imageSize.height)
        )
    }

    /// Zoom that fits `rect` (image coords, rotated through the mapping)
    /// filling `fill` of the view, capped.
    func zoomToFit(rect: CGRect, fill: CGFloat, maxZoom: CGFloat) -> CGFloat {
        let corners = [
            rect.origin,
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ].map(rot)
        var loX = corners[0].x, hiX = loX, loY = corners[0].y, hiY = loY
        for c in corners.dropFirst() {
            loX = min(loX, c.x); hiX = max(hiX, c.x)
            loY = min(loY, c.y); hiY = max(hiY, c.y)
        }
        let w = hiX - loX, h = hiY - loY
        guard w > 0, h > 0, baseScale > 0 else { return 1 }
        let z = min(
            viewSize.width / (w * baseScale),
            viewSize.height / (h * baseScale)
        ) * fill
        return min(max(1, z), maxZoom)
    }

    /// The whole image → view mapping as one transform, for Canvas drawing:
    /// `context.transform = fit.imageToViewTransform` then draw the image in
    /// `CGRect(origin: .zero, size: imageSize)`. EXACTLY matches `toView`:
    /// image center rides at the view center; the focus pan shifts by
    /// `scale*(focus − center)` in rotated space.
    var imageToViewTransform: CGAffineTransform {
        let c = imageCenter
        let f = focus
        let kcos = scale * cosR, ksin = scale * sinR
        return CGAffineTransform(
            a: kcos, b: ksin, c: -ksin, d: kcos,
            tx: viewSize.width / 2 - scale * ((f.x - c.x) + (c.x * cosR - c.y * sinR)),
            ty: viewSize.height / 2 - scale * ((f.y - c.y) + (c.x * sinR + c.y * cosR))
        )
    }
}

#if canImport(UIKit)
extension UIImage {
    /// Issue #4: bake the level rotation into a saved image (gallery shows
    /// files, and they must show the key level like the review screen did).
    /// Draws onto a grown canvas so no corner of the frame is cropped.
    func rotatedForLevel(angle: CGFloat) -> UIImage {
        if abs(angle) < 1e-4 { return self }
        guard let cg = cgImage else { return self }
        let c = abs(cos(angle)), s = abs(sin(angle))
        let w = size.width * c + size.height * s
        let h = size.width * s + size.height * c
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
        return renderer.image { ctx in
            let xf = CGAffineTransform.identity
                .translatedBy(x: w / 2, y: h / 2)
                .rotated(by: angle)
                .translatedBy(x: -size.width / 2, y: -size.height / 2)
            ctx.cgContext.concatenate(xf)
            ctx.cgContext.draw(cg, in: CGRect(origin: .zero, size: size))
        }
    }
}
#endif
