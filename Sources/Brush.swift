import CoreGraphics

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
}

/// A round brush tip. Has no erase flag: erasing is a stroke-time mode,
/// so any brush can erase with its own shape.
struct Brush: Sendable, Identifiable {
    enum Edge: Sendable { case hard, soft }

    /// Preset name; unique among presets, so it doubles as the id.
    let name: String
    var id: String { name }
    /// Diameter in image pixels at full pressure.
    var diameter: CGFloat
    /// Distance between dabs as a fraction of the current diameter.
    var spacing: CGFloat
    var edge: Edge
    var sizeCurve: Curve
    var opacityCurve: Curve
    var color: CGColor

    /// Used only if the shipped brush pack fails to load (see `BrushLibrary`).
    static let fallback = Brush(
        name: "Basic Round",
        diameter: 40,
        spacing: 0.2,
        edge: .soft,
        sizeCurve: .linear,
        opacityCurve: .linear,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    )
}
