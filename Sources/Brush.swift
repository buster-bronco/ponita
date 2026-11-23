import CoreGraphics

/// Maps a 0…1 sensor value (pressure) to a 0…1 output, Krita-style.
/// Piecewise-linear between control points; Krita uses a spline, close enough for now.
struct Curve: Sendable {
    /// Control points sorted by x, both axes in 0…1.
    let points: [CGPoint]

    static let linear = Curve(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)])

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

    /// Loosely modelled on MainStay from Essential_Brushes.bundle:
    /// gauss circle, 40px, spacing 0.2, pressure on size and opacity.
    static let mainStay = Brush(
        name: "MainStay",
        diameter: 40,
        spacing: 0.2,
        edge: .soft,
        sizeCurve: Curve(points: [
            CGPoint(x: 0, y: 0.0698697),
            CGPoint(x: 0.196891, y: 0.144105),
            CGPoint(x: 0.689119, y: 0.812227),
            CGPoint(x: 1, y: 1),
        ]),
        opacityCurve: Curve(points: [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0.325305, y: 0.288175),
            CGPoint(x: 0.727782, y: 0.924817),
            CGPoint(x: 1, y: 1),
        ]),
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    )

    /// Brushes offered in the picker.
    static let presets: [Brush] = [.mainStay]
}
