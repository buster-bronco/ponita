import CoreGraphics
import FillKit
import Observation

/// One input point of a stroke, already in image pixel coordinates.
struct StrokeSample {
    var point: CGPoint
    /// 0…1
    var pressure: CGFloat
}

/// how a surface stores pixels
/// premultiplied RGBA at the depth of the layer it paints
struct SurfaceFormat {
    let bitsPerComponent: Int
    let isFloat: Bool
    let space: CGColorSpace

    static let standard = SurfaceFormat(bitsPerComponent: 8, isFloat: false,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!)

    var bytesPerPixel: Int { 4 * bitsPerComponent / 8 }

    var bitmapInfo: UInt32 {
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        if isFloat { info.insert(.floatComponents) }
        switch bitsPerComponent {
        case 16: info.insert(.byteOrder16Little)
        case 32: info.insert(.byteOrder32Little)
        default: break
        }
        return info.rawValue
    }

    /// gray layers paint in an RGB space with the same curve
    init(bitsPerComponent: Int, isFloat: Bool, space: CGColorSpace) {
        self.bitsPerComponent = bitsPerComponent
        self.isFloat = isFloat
        self.space = space.model == .rgb ? space
            : CGColorSpace(name: isFloat ? CGColorSpace.extendedLinearSRGB
                           : bitsPerComponent > 8 ? CGColorSpace.linearSRGB : CGColorSpace.sRGB)!
    }

    init(of image: CGImage) {
        self.init(bitsPerComponent: image.bitsPerComponent, isFloat: image.bitmapInfo.contains(.floatComponents),
                  space: image.colorSpace ?? Self.standard.space)
    }

    func context(width: Int, height: Int, data: UnsafeMutableRawPointer? = nil, bytesPerRow: Int = 0) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: bitsPerComponent,
                  bytesPerRow: bytesPerRow, space: space, bitmapInfo: bitmapInfo)
    }
}

/// A rectangle of a surface's pixels, rows top to bottom, in the surface's own format
struct PixelTile {
    /// whole pixels, top-left origin
    let rect: CGRect
    var bytes: [UInt8]
}

/// A single editable bitmap the brush paints into.
/// Coordinates are image pixels with a top-left origin.
@Observable @MainActor
final class PaintSurface {
    /// What the view displays; refreshed after each batch of dabs.
    private(set) var snapshot: CGImage
    let size: CGSize
    /// lifted pixels shown over the surface while they're being transformed
    var floating: Floating?

    struct Floating {
        let image: CGImage
        var box: TransformBox
    }

    let format: SurfaceFormat
    /// counts pixel changes
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private let context: CGContext
    @ObservationIgnored private var stroke: Stroke?

    private struct Stroke {
        let brush: Brush
        let erasing: Bool
        /// Only recolour pixels that are already there, keeping their alpha.
        let alphaLocked: Bool
        /// dabs only land inside this, like the marquee's selection
        let clip: CGPath?
        let gradient: CGGradient
        /// How many dabs' worth of coverage stack up on the stroke's centre line.
        let overlap: CGFloat
        /// pixels as they were when the stroke began
        let before: CGImage
        /// bounds of every dab so far
        var dirty: CGRect = .null
        var last: StrokeSample
        /// Distance along the path until the next dab is due.
        var untilNextDab: CGFloat
    }

    /// paints at the image depth and in its colour space
    convenience init?(image: CGImage) {
        self.init(image: image, format: SurfaceFormat(of: image))
    }

    init?(image: CGImage, format: SurfaceFormat) {
        let width = image.width, height = image.height
        guard let context = format.context(width: width, height: height) else { return nil }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: rect)
        // Flip once so every later draw uses top-left image coordinates.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        guard let snapshot = context.makeImage() else { return nil }
        self.format = format
        self.context = context
        self.snapshot = snapshot
        self.size = rect.size
    }

    /// fully transparent, for a new layer
    convenience init?(size: CGSize, format: SurfaceFormat) {
        guard let image = format.context(width: Int(size.width), height: Int(size.height))?.makeImage()
        else { return nil }
        self.init(image: image, format: format)
    }

    /// memory the pixels take
    var byteCount: Int { context.bytesPerRow * context.height }

    // MARK: Stroke API

    func begin(at sample: StrokeSample, brush: Brush, erasing: Bool, alphaLocked: Bool = false,
               clip: CGPath? = nil) {
        // Erasing only changes alpha, so with alpha locked it does nothing (as in Krita).
        guard !(erasing && alphaLocked),
              let gradient = Self.softGradient(color: brush.color, in: context.colorSpace)
        else { return }

        var stroke = Stroke(brush: brush, erasing: erasing, alphaLocked: alphaLocked,
                            clip: clip, gradient: gradient,
                            overlap: Self.overlap(of: brush), before: snapshot,
                            last: sample, untilNextDab: 0)
        stamp(sample, stroke: &stroke)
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

    /// the pixels the stroke covered as they were before it, or nil if it changed nothing
    func end() -> PixelTile? {
        defer { stroke = nil }
        guard let stroke else { return nil }
        let rect = stroke.dirty.intersection(stroke.clip?.boundingBoxOfPath ?? .infinite)
            .integral.intersection(CGRect(origin: .zero, size: size))
        return tile(from: stroke.before, in: rect)
    }

    // MARK: Filling

    /// paints `color` through `mask`, a coverage mask the surface's size; nil covers everything
    /// returns the pixels it covered as they were before, or nil if it changed nothing
    func fill(_ mask: Mask?, color: CGColor, opacity: CGFloat, alphaLocked: Bool, clip: CGPath?) -> PixelTile? {
        let bounds = CGRect(origin: .zero, size: size)
        var rect = bounds
        if let mask {
            guard let covered = mask.bounds else { return nil }
            rect = CGRect(x: covered.x, y: covered.y, width: covered.width, height: covered.height)
        }
        if let clip { rect = rect.intersection(clip.boundingBoxOfPath.integral) }
        rect = rect.intersection(bounds)
        guard !rect.isEmpty else { return nil }
        let before = snapshot

        context.saveGState()
        defer { context.restoreGState() }
        if let clip {
            context.addPath(clip)
            context.clip()
        }
        if let mask {
            guard let image = mask.cropped(to: PixelRect(x: Int(rect.minX), y: Int(rect.minY),
                                                         width: Int(rect.width), height: Int(rect.height))).image
            else { return nil }
            // flipped about the rect's middle, so the mask's first row lands on the rect's top
            context.translateBy(x: 0, y: rect.minY + rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.clip(to: rect, mask: image)
        }
        context.setBlendMode(alphaLocked ? .sourceAtop : .normal)
        context.setAlpha(opacity)
        context.setFillColor(color)
        context.fill(rect)
        refresh()
        return tile(from: before, in: rect)
    }

    // MARK: Moving pixels

    /// takes the pixels inside `area` off the surface
    /// returns them cropped to the area's bounds, where those bounds are, and the tile that undoes the lift
    func lift(_ area: CGPath) -> (image: CGImage, rect: CGRect, before: PixelTile)? {
        let rect = area.boundingBoxOfPath.integral.intersection(CGRect(origin: .zero, size: size))
        // a CGImage drawn upright puts its first row at the top, so the path flips to match
        var toLifted = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -rect.minX, ty: rect.maxY)
        guard !rect.isEmpty, let before = tile(from: snapshot, in: rect),
              let cropped = snapshot.cropping(to: rect),
              let clip = area.copy(using: &toLifted),
              let lifted = format.context(width: Int(rect.width), height: Int(rect.height))
        else { return nil }
        lifted.addPath(clip)
        lifted.clip()
        lifted.draw(cropped, in: CGRect(origin: .zero, size: rect.size))
        guard let image = lifted.makeImage() else { return nil }

        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(area)
        context.clip()
        context.setBlendMode(.clear)
        context.fill(rect)
        refresh()
        return (image, rect, before)
    }

    /// draws `image` over the surface, scaled and flipped into `box`
    func place(_ image: CGImage, in box: TransformBox) {
        let rect = box.rect
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX, y: rect.midY)
        // images draw bottom row first, so upright needs the y axis turned back over
        context.scaleBy(x: box.flipX ? -1 : 1, y: box.flipY ? 1 : -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: -rect.width / 2, y: -rect.height / 2,
                                       width: rect.width, height: rect.height))
        refresh()
    }

    /// a copy of `image`'s pixels in `rect`, or nil if the rect is empty
    func tile(from image: CGImage, in rect: CGRect) -> PixelTile? {
        guard !rect.isEmpty, let cropped = image.cropping(to: rect) else { return nil }

        let width = Int(rect.width), height = Int(rect.height)
        let rowBytes = width * format.bytesPerPixel
        var bytes = [UInt8](repeating: 0, count: rowBytes * height)
        let copied = bytes.withUnsafeMutableBytes { buffer in
            guard let tile = format.context(width: width, height: height, data: buffer.baseAddress, bytesPerRow: rowBytes)
            else { return false }
            // same format, size and colour space, so this is a straight byte copy
            tile.setBlendMode(.copy)
            tile.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return copied ? PixelTile(rect: rect, bytes: bytes) : nil
    }

    // MARK: Undo

    /// exchanges the tile's pixels with the surface's, so a second swap puts both back
    func swap(_ tile: inout PixelTile) {
        guard let data = context.data else { return }
        // memory rows run top to bottom, matching the tile's top-left rect
        let surface = data.assumingMemoryBound(to: UInt8.self)
        let x = Int(tile.rect.minX), y = Int(tile.rect.minY)
        let pixelBytes = format.bytesPerPixel
        let rowBytes = Int(tile.rect.width) * pixelBytes
        let height = Int(tile.rect.height)
        let temp = UnsafeMutableRawPointer.allocate(byteCount: rowBytes, alignment: pixelBytes)
        defer { temp.deallocate() }
        tile.bytes.withUnsafeMutableBytes { tileBytes in
            guard let tileStart = tileBytes.baseAddress else { return }
            for row in 0..<height {
                let surfaceRow = surface + (y + row) * context.bytesPerRow + x * pixelBytes
                let tileRow = tileStart + row * rowBytes
                temp.copyMemory(from: surfaceRow, byteCount: rowBytes)
                UnsafeMutableRawPointer(surfaceRow).copyMemory(from: tileRow, byteCount: rowBytes)
                tileRow.copyMemory(from: temp, byteCount: rowBytes)
            }
        }
        refresh()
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
            stamp(dab, stroke: &stroke)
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

    private func stamp(_ sample: StrokeSample, stroke: inout Stroke) {
        let brush = stroke.brush
        let radius = diameter(for: sample.pressure, brush: brush) / 2
        let opacity = brush.opacity * brush.opacityCurve(sample.pressure)
        guard opacity > 0 else { return }

        // Several dabs overlap each point, so per-dab alpha is chosen so their
        // build-up on the centre line lands on the target opacity instead of saturating.
        let alpha = 1 - pow(1 - opacity, 1 / stroke.overlap)

        context.saveGState()
        defer { context.restoreGState() }
        if let clip = stroke.clip {
            context.addPath(clip)
            context.clip()
        }
        // Source-atop keeps the destination's alpha exactly and only tints what's there.
        context.setBlendMode(stroke.erasing ? .destinationOut
                             : stroke.alphaLocked ? .sourceAtop : .normal)
        context.setAlpha(alpha)

        let center = sample.point
        stroke.dirty = stroke.dirty.union(CGRect(x: center.x - radius - 1, y: center.y - radius - 1,
                                                 width: radius * 2 + 2, height: radius * 2 + 2))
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
        revision += 1
        if let image = context.makeImage() { snapshot = image }
    }
}
