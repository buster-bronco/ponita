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

    /// `layers` top first, as a .kra lists them, drawn into a `size` image.
    /// `pixels` gives a layer's own pixels in the document's encoding, nil for none
    public func image(of layers: [Layer], size: CGSize, pixels: (Layer) -> CIImage?) -> CIImage {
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
                    source = image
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

    /// `source` painted onto `below` in `mode`, as a paint tool lays pixels on a layer
    /// `lockAlpha` keeps `below`'s alpha, like Krita's alpha lock
    public static func blend(_ source: CIImage, onto below: CIImage, mode: BlendMode, opacity: Float,
                             lockAlpha: Bool) -> CIImage {
        Kernel.composite.apply(extent: below.extent,
                               arguments: [source, below, opacity, Float(mode.rawValue), lockAlpha ? 1 : 0]) ?? below
    }

    /// `image` as a bitmap at the document's depth, tagged with its colour space
    public func render(_ image: CIImage) -> CGImage? {
        let format: CIFormat = switch (self.format.bitsPerComponent, self.format.isFloat) {
        case (32, _): .RGBAf
        case (16, true): .RGBAh
        case (16, false): .RGBA16
        default: .RGBA8
        }
        return context.createCGImage(image, from: image.extent, format: format, colorSpace: self.format.space)
    }

    /// `image` drawn into a GPU target the same size, like a view's drawable; only `rect` when given,
    /// in Core Image's bottom-left coordinates
    public func draw(_ image: CIImage, in rect: CGRect? = nil, to destination: CIRenderDestination) throws {
        if let rect {
            try context.startTask(toRender: image, from: rect, to: destination, at: rect.origin)
        } else {
            try context.startTask(toRender: image, to: destination)
        }
    }
}

extension CIImage {
    /// `image`'s stored values as they are, the way the compositor blends them
    public convenience init(encoded image: CGImage) {
        self.init(cgImage: image, options: [.colorSpace: NSNull()])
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
        let compositor = Compositor(format: format)
        return compositor.render(compositor.image(
            of: document.layers, size: CGSize(width: document.width, height: document.height),
            pixels: { images[$0.id].map(CIImage.init(encoded:)) }))
    }
}
