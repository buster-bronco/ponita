import BrushKit
import CoreGraphics
import Foundation

/// Maps a 0…1 sensor value (pressure) to a 0…1 output, Krita-style.
/// Piecewise-linear between control points; Krita uses a spline, close enough for now.
struct Curve: Sendable {
    /// Control points sorted by x, both axes in 0…1.
    let points: [CGPoint]

    static let linear = Curve(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)])

    /// Ignores the input.
    static func constant(_ y: CGFloat) -> Curve {
        Curve(points: [CGPoint(x: 0, y: y), CGPoint(x: 1, y: y)])
    }

    func callAsFunction(_ x: CGFloat) -> CGFloat {
        let x = min(max(x, 0), 1)
        guard let first = points.first, let last = points.last else { return x }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }
        for (a, b) in zip(points, points.dropFirst()) where x <= b.x {
            let t = b.x > a.x ? (x - a.x) / (b.x - a.x) : 0
            return a.y + (b.y - a.y) * t
        }
        return last.y
    }

    /// Same shape with every output multiplied by `factor`.
    func scaled(by factor: CGFloat) -> Curve {
        Curve(points: points.map { CGPoint(x: $0.x, y: $0.y * factor) })
    }
}

/// the Krita preset an imported brush came from
struct BrushSource: Sendable {
    /// bundle file name, like "Essential Brushes"
    let pack: String
    /// Krita paintop id
    let engine: String
    /// the preset's own PNG
    let thumbnail: Data
    /// enabled Krita settings the engine can't paint yet
    let unsupported: [String]
}

/// A round brush tip. Eraser mode lets any brush erase with its own shape;
/// a preset whose `compositeOp` is "erase" always erases.
struct Brush: Sendable, Identifiable {
    /// Preset name; unique among presets, so it doubles as the id.
    let name: String
    var id: String { name }
    /// Diameter in image pixels at full pressure.
    var diameter: CGFloat
    /// Distance between dabs as a fraction of the current diameter.
    var spacing: CGFloat
    /// shape of one dab
    var tip: RoundTip
    var sizeCurve: Curve
    /// opacity of the whole stroke, 0…1
    var opacity: CGFloat
    /// opacity of each dab by pressure, 0…1
    var opacityCurve: Curve
    /// Krita composite op id from the preset's `CompositeOp`; only "normal" and "erase" paint
    var compositeOp = "normal"
    /// nil for brushes not imported from a preset
    var source: BrushSource? = nil

    /// Used only if the shipped brush pack fails to load (see `BrushLibrary`).
    static let fallback = Brush(
        name: "Basic Round",
        diameter: 40,
        spacing: 0.2,
        tip: RoundTip(falloff: .plain, horizontalFade: 1, verticalFade: 1, antialiased: true),
        sizeCurve: .linear,
        opacity: 1,
        opacityCurve: .linear
    )
}
