import SwiftUI

/// How the canvas sits on screen: rotated and scaled about its center, then offset.
/// Matches `.rotationEffect(angle).scaleEffect(zoom).offset(pan)` on a canvas centered in its container.
/// Points passed in are relative to the container's center, in screen points.
struct ViewTransform: Equatable {
    /// 1 = canvas fitted to the view.
    var zoom: CGFloat = 1
    var angle: Angle = .zero
    /// Canvas center's offset from the container center.
    var pan: CGSize = .zero

    mutating func pan(by d: CGSize) {
        pan.width += d.width
        pan.height += d.height
    }

    /// Scales by `factor` (limited to keep `zoom` in `limits`), keeping the content under `f` in place.
    mutating func zoom(by factor: CGFloat, about f: CGPoint, limits: ClosedRange<CGFloat>) {
        guard factor.isFinite, factor > 0 else { return }
        let m = min(max(zoom * factor, limits.lowerBound), limits.upperBound) / zoom
        pan = CGSize(width: f.x + m * (pan.width - f.x),
                     height: f.y + m * (pan.height - f.y))
        zoom *= m
    }

    /// Rotates by `delta`, keeping the content under `f` in place.
    mutating func rotate(by delta: Angle, about f: CGPoint) {
        let v = Self.rotate(CGPoint(x: pan.width - f.x, y: pan.height - f.y), by: delta)
        pan = CGSize(width: f.x + v.x, height: f.y + v.y)
        // Keep in (-180°, 180°] so resetting animates the short way round.
        var degrees = (angle + delta).degrees.truncatingRemainder(dividingBy: 360)
        if degrees > 180 { degrees -= 360 } else if degrees <= -180 { degrees += 360 }
        angle = .degrees(degrees)
    }

    /// Keeps part of the canvas on screen: the view center may sit at most
    /// `min(view) / 2 - visible` points outside the canvas, measured along the canvas's own axes.
    /// - Parameters:
    ///   - canvas: the canvas's fitted size, before zoom.
    ///   - view: the container's size.
    mutating func clamp(canvas: CGSize, view: CGSize, visible: CGFloat = 80) {
        guard canvas.width > 0, canvas.height > 0, zoom > 0 else { return }
        let slack = max(0, min(view.width, view.height) / 2 - visible) / zoom
        // The view center in canvas-local coordinates (unrotated, unscaled, from the canvas center).
        var local = Self.rotate(CGPoint(x: -pan.width / zoom, y: -pan.height / zoom), by: -angle)
        let maxX = canvas.width / 2 + slack, maxY = canvas.height / 2 + slack
        local.x = min(max(local.x, -maxX), maxX)
        local.y = min(max(local.y, -maxY), maxY)
        let p = Self.rotate(local, by: angle)
        pan = CGSize(width: -p.x * zoom, height: -p.y * zoom)
    }

    /// Rotation in y-down screen space: positive is clockwise, like `rotationEffect`.
    private static func rotate(_ p: CGPoint, by a: Angle) -> CGPoint {
        let c = cos(a.radians), s = sin(a.radians)
        return CGPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
    }
}
