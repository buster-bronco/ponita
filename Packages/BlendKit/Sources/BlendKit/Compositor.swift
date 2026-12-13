import CoreImage
import KraKit

/// Draws a layer tree the way Krita does, blending the document's encoded values at its depth.
public struct Compositor: Sendable {
    public let format: SurfaceFormat
    private let context: CIContext

    public init(format: SurfaceFormat) {
        self.format = format
        context = CIContext(options: [
            .workingColorSpace: NSNull(),
            .workingFormat: CIFormat.RGBAf,
            .cacheIntermediates: false,
        ])
    }

    /// `layers` top first, as a .kra lists them; `pixels` gives a layer's own pixels, nil for none
    public func image(of layers: [Layer], size: CGSize, pixels: (Layer) -> CGImage?) -> CIImage {
        let extent = CGRect(origin: .zero, size: size)
        let clear = CIImage(color: .clear).cropped(to: extent)

        func composite(_ layers: [Layer], onto base: CIImage, opacity: Float) -> CIImage {
            layers.reversed().filter(\.visible).reduce(base) { below, layer in
                let opacity = opacity * Float(layer.opacityFraction)
                let source: CIImage
                if let children = layer.children {
                    if layer.passThrough { return composite(children, onto: below, opacity: opacity) }
                    source = composite(children, onto: clear, opacity: 1)
                } else if let image = pixels(layer) {
                    source = CIImage(cgImage: image, options: [.colorSpace: NSNull()])
                } else {
                    return below
                }
                let mode = BlendMode(krita: layer.compositeOp) ?? .normal
                return Kernel.composite.apply(
                    extent: extent,
                    arguments: [source, below, opacity, Float(mode.rawValue), layer.inheritsAlpha ? 1 : 0]
                ) ?? below
            }
        }

        return composite(layers, onto: clear, opacity: 1)
    }

    public func render(_ layers: [Layer], size: CGSize, pixels: (Layer) -> CGImage?) -> CGImage? {
        let format: CIFormat = switch (self.format.bitsPerComponent, self.format.isFloat) {
        case (32, _): .RGBAf
        case (16, true): .RGBAh
        case (16, false): .RGBA16
        default: .RGBA8
        }
        return context.createCGImage(image(of: layers, size: size, pixels: pixels),
                                     from: CGRect(origin: .zero, size: size),
                                     format: format, colorSpace: self.format.space)
    }
}

extension KraArchive {
    /// the document's paint layers composited the way Krita draws them
    public func render() throws -> CGImage? {
        let document = try document()
        var images: [Layer.ID: CGImage] = [:]
        for layer in document.layers.flattened where layer.kind == .paint {
            images[layer.id] = try image(of: layer, in: document)
        }
        let format = images.values.first.map(SurfaceFormat.init(of:))
            ?? SurfaceFormat(bitsPerComponent: 8, isFloat: false,
                             space: colorSpace(of: document) ?? SurfaceFormat.standard.space)
        return Compositor(format: format).render(
            document.layers, size: CGSize(width: document.width, height: document.height),
            pixels: { images[$0.id] })
    }
}
