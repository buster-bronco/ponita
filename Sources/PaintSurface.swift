import CoreGraphics
import Observation

/// One input point of a stroke, already in image pixel coordinates.
struct StrokeSample {
    var point: CGPoint
    /// 0…1
    var pressure: CGFloat
}

/// A single editable bitmap the brush paints into.
/// Coordinates are image pixels with a top-left origin.
@Observable @MainActor
final class PaintSurface {
    /// What the view displays; refreshed after each batch of dabs.
    private(set) var snapshot: CGImage
    let size: CGSize

    @ObservationIgnored private let context: CGContext
    @ObservationIgnored private var stroke: Stroke?

    private struct Stroke {
        let brush: Brush
        let erasing: Bool
        /// Only recolour pixels that are already there, keeping their alpha.
        let alphaLocked: Bool
        let gradient: CGGradient
        /// How many dabs' worth of coverage stack up on the stroke's centre line.
        let overlap: CGFloat
        var last: StrokeSample
        /// Distance along the path until the next dab is due.
        var untilNextDab: CGFloat
    }

    init?(image: CGImage) {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: rect)
        // Flip once so every later draw uses top-left image coordinates.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        guard let snapshot = context.makeImage() else { return nil }
        self.context = context
        self.snapshot = snapshot
        self.size = rect.size
    }

    /// fully transparent, for a new layer
    convenience init?(size: CGSize) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage()
        else { return nil }
        self.init(image: image)
    }

    // MARK: Stroke API

    func begin(at sample: StrokeSample, brush: Brush, erasing: Bool, alphaLocked: Bool = false) {
        // Erasing only changes alpha, so with alpha locked it does nothing (as in Krita).
        guard !(erasing && alphaLocked),
              let gradient = Self.softGradient(color: brush.color, in: context.colorSpace)
        else { return }

        var stroke = Stroke(brush: brush, erasing: erasing, alphaLocked: alphaLocked,
                            gradient: gradient,
                            overlap: Self.overlap(of: brush),
                            last: sample, untilNextDab: 0)
        stamp(sample, stroke: stroke)
        stroke.untilNextDab = step(for: sample.pressure, brush: brush)
        self.stroke = stroke
        refresh()
    }

    func extend(to samples: [StrokeSample]) {
        guard var stroke, !samples.isEmpty else { return }
        for sample in samples {
            walk(from: stroke.last, to: sample, stroke: &stroke)
            stroke.last = sample
        }
        self.stroke = stroke
        refresh()
    }

    func end() {
        stroke = nil
    }

    // MARK: Dabs

    /// Places dabs every `spacing × diameter` px along the segment,
    /// carrying leftover distance so density doesn't depend on event rate.
    private func walk(from a: StrokeSample, to b: StrokeSample, stroke: inout Stroke) {
        let dx = b.point.x - a.point.x, dy = b.point.y - a.point.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return }

        var travelled = stroke.untilNextDab
        while travelled <= length {
            let t = travelled / length
            let dab = StrokeSample(
                point: CGPoint(x: a.point.x + dx * t, y: a.point.y + dy * t),
                pressure: a.pressure + (b.pressure - a.pressure) * t)
            stamp(dab, stroke: stroke)
            travelled += step(for: dab.pressure, brush: stroke.brush)
        }
        stroke.untilNextDab = travelled - length
    }

    private func step(for pressure: CGFloat, brush: Brush) -> CGFloat {
        max(brush.spacing * diameter(for: pressure, brush: brush), 1)
    }

    private func diameter(for pressure: CGFloat, brush: Brush) -> CGFloat {
        max(brush.diameter * brush.sizeCurve(pressure), 1)
    }

    private func stamp(_ sample: StrokeSample, stroke: Stroke) {
        let brush = stroke.brush
        let radius = diameter(for: sample.pressure, brush: brush) / 2
        let opacity = brush.opacity * brush.opacityCurve(sample.pressure)
        guard opacity > 0 else { return }

        // Several dabs overlap each point, so per-dab alpha is chosen so their
        // build-up on the centre line lands on the target opacity instead of saturating.
        let alpha = 1 - pow(1 - opacity, 1 / stroke.overlap)

        context.saveGState()
        defer { context.restoreGState() }
        // Source-atop keeps the destination's alpha exactly and only tints what's there.
        context.setBlendMode(stroke.erasing ? .destinationOut
                             : stroke.alphaLocked ? .sourceAtop : .normal)
        context.setAlpha(alpha)

        let center = sample.point
        switch brush.edge {
        case .soft:
            context.drawRadialGradient(
                stroke.gradient,
                startCenter: center, startRadius: 0,
                endCenter: center, endRadius: radius,
                options: [])
        case .hard:
            context.setFillColor(brush.color)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                           width: radius * 2, height: radius * 2))
        }
    }

    /// Dab coverage at distance `r` from the centre, in radii (0…1).
    /// Soft is a Gaussian (σ = 0.4 r) shifted to reach zero at the rim; a linear
    /// cone peaks too sharply and shows ripples at the dab spacing.
    private static func falloff(_ r: CGFloat, edge: Brush.Edge) -> CGFloat {
        guard r <= 1 else { return 0 }
        switch edge {
        case .hard:
            return 1
        case .soft:
            let sigma: CGFloat = 0.4
            let rim = exp(-1 / (2 * sigma * sigma))
            return (exp(-(r * r) / (2 * sigma * sigma)) - rim) / (1 - rim)
        }
    }

    /// Sum of dab coverage at one centre-line point for dabs spaced
    /// `spacing × diameter` apart. Size-independent, since spacing scales with size.
    private static func overlap(of brush: Brush) -> CGFloat {
        let step = 2 * max(brush.spacing, 0.01)  // in radii
        var total = falloff(0, edge: brush.edge)
        var k: CGFloat = 1
        while k * step <= 1 {
            total += 2 * falloff(k * step, edge: brush.edge)
            k += 1
        }
        return max(total, 1)
    }

    private static func softGradient(color: CGColor, in space: CGColorSpace?) -> CGGradient? {
        let stops = 16
        var colors: [CGColor] = []
        var locations: [CGFloat] = []
        for i in 0...stops {
            let r = CGFloat(i) / CGFloat(stops)
            colors.append(color.copy(alpha: color.alpha * falloff(r, edge: .soft)) ?? color)
            locations.append(r)
        }
        return CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)
    }

    private func refresh() {
        if let image = context.makeImage() { snapshot = image }
    }
}
