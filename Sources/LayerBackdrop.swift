import SwiftUI
import CoreImage
import KraKit

/// Small blurred renders of each layer's own pixels, for the layer docker's row backgrounds.
@MainActor
enum LayerBackdrops {
    /// Render width in pixels; the blur hides the upscaling.
    static let width: CGFloat = 320
    /// In render pixels; about 1.5% of the width, so ~7 pt across a docker row.
    static let blurSigma: CGFloat = 5
    static let saturation: CGFloat = 1.3

    private static let context = CIContext()

    /// Every layer in the tree that has pixels to show, keyed by ID.
    static func render(_ layers: [Layer], stack: LayerStack) -> [Layer.ID: CGImage] {
        var images: [Layer.ID: CGImage] = [:]
        func walk(_ layers: [Layer]) {
            for layer in layers {
                if let image = render(layer, stack: stack) {
                    images[layer.id] = image
                }
                walk(layer.children ?? [])
            }
        }
        walk(layers)
        return images
    }

    /// Skips layers `LayerContent` would draw nothing for.
    private static func hasContent(_ layer: Layer, in stack: LayerStack) -> Bool {
        switch layer.kind {
        case .paint: stack.surfaces[layer.id] != nil
        case .generator: layer.generator?.color != nil
        case .group: !(layer.children ?? []).isEmpty
        default: false
        }
    }

    /// One layer's backdrop; nil when it has nothing to show
    static func render(_ layer: Layer, stack: LayerStack) -> CGImage? {
        guard hasContent(layer, in: stack), stack.size.width > 0, stack.size.height > 0 else { return nil }
        let size = CGSize(width: width, height: (width * stack.size.height / stack.size.width).rounded(.up))
        let renderer = ImageRenderer(content: LayerContent(layer: layer, stack: stack)
            .frame(width: size.width, height: size.height))
        renderer.scale = 1
        guard let small = renderer.cgImage else { return nil }

        let input = CIImage(cgImage: small)
        // Clamped first so the blur doesn't fade out at the image's edges.
        let output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: blurSigma)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
            .cropped(to: input.extent)
        return context.createCGImage(output, from: input.extent)
    }
}

/// A blurred layer render filling its frame's width, centred vertically.
struct LayerBackdrop: View {
    let image: CGImage
    /// The document's size, which the image shares the aspect ratio of.
    let aspect: CGSize

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = max(size.width / max(aspect.width, 1), size.height / max(aspect.height, 1))
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: aspect.width * scale, height: aspect.height * scale)
                .position(x: size.width / 2, y: size.height / 2)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
