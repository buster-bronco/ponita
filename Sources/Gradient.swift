import BlendKit
import GradientKit
import KraKit
import SwiftUI

extension GradientShape {
    var title: String {
        switch self {
        case .linear: "Linear"
        case .bilinear: "Bi-Linear"
        case .radial: "Radial"
        case .square: "Square"
        case .conical: "Conical"
        case .conicalSymmetric: "Conical Symmetric"
        case .spiral: "Spiral"
        case .reverseSpiral: "Reverse Spiral"
        }
    }

    var icon: String {
        switch self {
        case .linear: "square.fill.and.line.vertical.and.square"
        case .bilinear: "arrow.left.and.right"
        case .radial: "circle.circle"
        case .square: "square.square"
        case .conical: "circle.lefthalf.striped.horizontal"
        case .conicalSymmetric: "circle.righthalf.filled"
        case .spiral: "hurricane"
        case .reverseSpiral: "arrow.trianglehead.counterclockwise"
        }
    }
}

extension GradientRepeat {
    var title: String {
        switch self {
        case .none: "None"
        case .forwards: "Forwards"
        case .alternate: "Alternate"
        }
    }

    var icon: String {
        switch self {
        case .none: "arrow.right.to.line"
        case .forwards: "repeat"
        case .alternate: "arrow.left.arrow.right"
        }
    }
}

/// the gradient tool's options, kept app-wide like Krita's tool settings
struct GradientOptions: Codable, Equatable {
    var shape = GradientShape.linear
    var repeats = GradientRepeat.none
    var reverse = false
    var dither = false
    /// Krita composite op id
    var blendMode = BlendMode.normal.kritaID
}

extension PaintColors.RGB {
    var gradientColor: KritaGradient.RGBA { KritaGradient.RGBA(red: red, green: green, blue: blue) }
}

extension Document {
    /// paints `gradient` along `start` to `end` on the selected layer the way Krita's gradient tool does,
    /// as one undo step
    /// the gradient from `start` to `end` as `surface` would blend it, masked by `mask`; nil when the line has no length
    func gradientPreview(_ gradient: KritaGradient, from start: CGPoint, to end: CGPoint, options: GradientOptions,
                         colors: PaintColors, opacity: CGFloat, on surface: PaintSurface,
                         mask: CIImage?) -> PaintSurface.Preview? {
        guard start != end, let srgb = CGColorSpace(name: CGColorSpace.extendedSRGB) else { return nil }
        let baked = gradient.baked(foreground: colors.foreground.gradientColor,
                                   background: colors.background.gradientColor)
        let stops = baked.stops.compactMap { stop -> ColorStop? in
            let c = stop.color
            guard let color = CGColor(colorSpace: srgb, components: [c.red, c.green, c.blue, c.alpha]),
                  let encoded = surface.encoded(color) else { return nil }
            return ColorStop(offset: Float(stop.offset), color: encoded)
        }
        var image = GradientImage(stops: stops, start: start, end: end)
        image.shape = options.shape
        image.repeats = options.repeats
        image.reverse = options.reverse
        // one step of the surface's depth; float depths don't band
        if options.dither, !surface.format.isFloat {
            image.dither = 1 / Float((1 << surface.format.bitsPerComponent) - 1)
        }
        guard let source = image.image(size: stack.size) else { return nil }
        let rect = (selectionArea?.boundingBoxOfPath.integral ?? .infinite)
            .intersection(CGRect(origin: .zero, size: stack.size))
        return PaintSurface.Preview(source: source, mode: BlendMode(krita: options.blendMode) ?? .normal,
                                    opacity: Float(opacity), alphaLocked: stack.alphaLocked(selection),
                                    mask: mask, rect: rect)
    }

    /// paints `preview` onto the selected layer as one undo step, making the frame's keyframe first if it needs one
    func paintGradient(_ preview: PaintSurface.Preview) {
        guard let target = strokeTarget() else { return }
        let tile = target.surface.paint(preview.source, mode: preview.mode, opacity: CGFloat(preview.opacity),
                                        alphaLocked: preview.alphaLocked, clip: selectionArea,
                                        compositor: stack.compositor)
        recordPaint("Gradient", surface: target.surface, tile: tile, keyEdit: target.keyEdit)
    }

    /// the selection as a grey mask in Core Image's space; nil without a selection
    func selectionMask() -> CIImage? {
        guard let area = selectionArea,
              let context = CGContext(data: nil, width: Int(stack.size.width), height: Int(stack.size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        // the path is top-left; the bitmap's rows start at the bottom
        context.translateBy(x: 0, y: stack.size.height)
        context.scaleBy(x: 1, y: -1)
        context.addPath(area)
        context.setFillColor(gray: 1, alpha: 1)
        context.fillPath()
        return context.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
    }
}

/// the gradient's drag line with a dot at each end, drawn in canvas space
struct GradientGuide: View {
    /// image pixels, top-left origin
    let start: CGPoint
    let end: CGPoint
    let imageSize: CGSize
    let zoom: CGFloat

    var body: some View {
        Canvas { context, size in
            let scale = CGSize(width: size.width / imageSize.width, height: size.height / imageSize.height)
            let a = CGPoint(x: start.x * scale.width, y: start.y * scale.height)
            let b = CGPoint(x: end.x * scale.width, y: end.y * scale.height)
            var line = Path()
            line.move(to: a)
            line.addLine(to: b)
            let radius = 4 / zoom
            var dots = Path()
            for p in [a, b] { dots.addEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)) }
            // dark under light, so it shows on any colour
            context.stroke(line, with: .color(.black.opacity(0.6)), lineWidth: 3 / zoom)
            context.stroke(line, with: .color(.white), lineWidth: 1.5 / zoom)
            context.fill(dots, with: .color(.white))
            context.stroke(dots, with: .color(.black.opacity(0.6)), lineWidth: 1 / zoom)
        }
        .allowsHitTesting(false)
    }
}
