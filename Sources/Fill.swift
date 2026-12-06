import SwiftUI
import FillKit
import KraKit

/// what a fill covers, as Krita's Fill Mode
enum FillMode: String, Codable, CaseIterable, Identifiable {
    case contiguous, similar, selection, lasso

    var id: Self { self }

    var title: String {
        switch self {
        case .contiguous: "Contiguous Region"
        case .similar: "Regions of Similar Color"
        case .selection: "Current Selection"
        case .lasso: "Lasso Around Line Art"
        }
    }

    var icon: String {
        switch self {
        case .contiguous: "drop.fill"
        case .similar: "circle.grid.2x2.fill"
        case .selection: "lasso.badge.sparkles"
        case .lasso: "lasso"
        }
    }
}

/// which pixels a fill compares colours on, as Krita's Reference
enum FillReference: String, Codable, CaseIterable, Identifiable {
    case current, all, labeled

    var id: Self { self }

    var title: String {
        switch self {
        case .current: "Current Layer"
        case .all: "All Layers"
        case .labeled: "Color Labeled Layers"
        }
    }

    var icon: String {
        switch self {
        case .current: "square"
        case .all: "square.3.layers.3d"
        case .labeled: "tag"
        }
    }
}

extension Layer.ColorLabel: @retroactive Codable {}

/// the fill tool's options, kept app-wide like Krita's tool settings
struct FillOptions: Codable, Equatable {
    var mode = FillMode.contiguous
    var reference = FillReference.current
    /// the labels a color labeled reference composites
    var labels: Set<Layer.ColorLabel> = [.blue]
    var region = RegionFill()
    var useSelectionAsBoundary = true
    var untilBoundaryColor = false
    /// packed like `RGBAImage.pixel`; opaque black
    var boundaryColor: UInt32 = 0xFF00_0000
    var lasso = LassoFill()
}

/// why a lasso fill painted nothing
enum LassoFillMiss {
    case noLineArt, nothingEnclosed

    var message: String {
        switch self {
        case .noLineArt: "No visible layer has the line art color label"
        case .nothingEnclosed: "Nothing enclosed inside the lasso"
        }
    }
}

extension Document {
    /// fills at `point` the way Krita's Fill tool does, as one undo step
    func fill(at point: CGPoint, options: FillOptions, color: CGColor, opacity: CGFloat) {
        guard CGRect(origin: .zero, size: stack.size).contains(point),
              let target = strokeTarget() else { return }
        let surface = target.surface
        var mask: Mask?
        if options.mode == .selection {
            guard selectionArea != nil else { return }
        } else {
            guard let reference = reference(options, target: surface) else { return }
            let boundary = options.useSelectionAsBoundary ? selectionArea.map { Mask($0, size: stack.size) } : nil
            var region = options.region
            if options.untilBoundaryColor { region.boundaryColor = options.boundaryColor }
            mask = region.adjusted(region.mask(in: reference, x: Int(point.x), y: Int(point.y),
                                               contiguous: options.mode == .contiguous, boundary: boundary),
                                   in: reference)
        }
        let tile = surface.fill(mask, color: color, opacity: opacity,
                                alphaLocked: stack.alphaLocked(selection), clip: selectionArea)
        recordPaint("Fill", surface: surface, tile: tile, keyEdit: target.keyEdit)
    }

    /// lasso fill using the labeled layers as line art
    /// the painted layer is left out of the line art
    func lassoFill(_ points: [CGPoint], options: FillOptions, color: CGColor, opacity: CGFloat) -> LassoFillMiss? {
        guard points.count >= 3 else { return nil }
        let layers = Self.labeled(stack.layers, labels: options.labels, excluding: selection)
        guard !layers.isEmpty, let lineArt = composite(layers) else { return .noLineArt }
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        let mask = options.lasso.mask(line: options.lasso.lineArt(in: lineArt), lasso: Mask(path, size: stack.size))
        guard mask.bounds != nil else { return .nothingEnclosed }
        // a miss makes no keyframe
        guard let target = strokeTarget() else { return nil }
        let tile = target.surface.fill(mask, color: color, opacity: opacity,
                                       alphaLocked: stack.alphaLocked(selection), clip: selectionArea)
        recordPaint("Fill", surface: target.surface, tile: tile, keyEdit: target.keyEdit)
        return nil
    }

    private func reference(_ options: FillOptions, target: PaintSurface) -> RGBAImage? {
        let layers: [Layer]
        switch options.reference {
        case .current: return RGBAImage(target.snapshot, size: stack.size)
        case .all: layers = stack.layers
        case .labeled: layers = Self.labeled(stack.layers, labels: options.labels, excluding: nil)
        }
        // no labeled layers falls back to the current layer
        guard !layers.isEmpty else { return RGBAImage(target.snapshot, size: stack.size) }
        return composite(layers)
    }

    /// `layers` drawn together at canvas size
    private func composite(_ layers: [Layer]) -> RGBAImage? {
        stack.render(layers).flatMap { RGBAImage($0, size: stack.size) }
    }

    /// the visible layers carrying one of `labels`; a labeled group comes whole, and other groups keep only their labeled layers
    /// skips the `excluding` layer
    private static func labeled(_ layers: [Layer], labels: Set<Layer.ColorLabel>, excluding: Layer.ID?) -> [Layer] {
        layers.compactMap { layer in
            guard layer.visible, layer.id != excluding else { return nil }
            if labels.contains(layer.colorLabel) { return layer }
            guard let children = layer.children else { return nil }
            let kept = labeled(children, labels: labels, excluding: excluding)
            guard !kept.isEmpty else { return nil }
            var group = layer
            group.children = kept
            return group
        }
    }
}

extension RGBAImage {
    /// `image` drawn at `size` in premultiplied sRGB
    init?(_ image: CGImage, size: CGSize) {
        let width = Int(size.width), height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, pixels: pixels)
    }
}

extension Mask {
    /// `path` filled at `size`, by the winding rule
    init(_ path: CGPath, size: CGSize) {
        let width = Int(size.width), height = Int(size.height)
        var values = [UInt8](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return }
            // memory rows run top to bottom, so top-left image coordinates need the y axis flipped
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(path)
            context.fillPath(using: .winding)
        }
        self.init(width: width, height: height, values: values)
    }

    /// a grayscale image of the mask, white where covered
    var image: CGImage? {
        guard let provider = CGDataProvider(data: Data(values) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
