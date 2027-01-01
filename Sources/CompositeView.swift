import BlendKit
import CoreImage
import KraKit
import MetalKit
import SwiftUI

/// Every layer blended the way Krita draws them, at the document's full size.
/// Its own view so a stroke only rebuilds the composite, not the canvas around it.
struct LayerComposite: View {
    let stack: LayerStack
    /// image pixels draw as hard squares, as Krita shows them from 200%
    let hardPixels: Bool

    var body: some View {
        CompositeView(frame: CompositeFrame(stack: stack), compositor: stack.compositor, hardPixels: hardPixels)
    }
}

/// what a canvas frame shows, and enough to tell which pixels changed since another frame
private struct CompositeFrame {
    struct Mark {
        let surface: PaintSurface
        let revision: Int
        let floating: TransformBox?
    }

    let image: CIImage
    let layers: [Layer]
    let marks: [Layer.ID: Mark]

    @MainActor init(stack: LayerStack) {
        image = stack.composite()
        layers = stack.layers
        marks = stack.surfaces.mapValues { Mark(surface: $0, revision: $0.revision, floating: $0.floating?.box) }
    }

    /// pixels that differ from `earlier`, top-left image coordinates; nil when everything may
    @MainActor func changed(since earlier: CompositeFrame) -> CGRect? {
        guard layers == earlier.layers, image.extent == earlier.image.extent,
              Set(marks.keys) == Set(earlier.marks.keys) else { return nil }
        var rect = CGRect.null
        for (id, mark) in marks {
            guard let was = earlier.marks[id], was.surface === mark.surface else { return nil }
            if was.revision != mark.revision {
                guard let changed = mark.surface.changed(since: was.revision) else { return nil }
                rect = rect.union(changed)
            }
            if was.floating != mark.floating {
                // the box's pixels draw a pixel past it when smoothed
                rect = rect.union((was.floating?.rect ?? .null).union(mark.floating?.rect ?? .null)
                    .insetBy(dx: -1, dy: -1))
            }
        }
        return rect
    }
}

/// draws the composite on the GPU, one drawable pixel per image pixel
/// a stroke frame redraws only the pixels it changed into a texture kept between frames
private struct CompositeView: UIViewRepresentable {
    let frame: CompositeFrame
    let compositor: Compositor
    let hardPixels: Bool

    private static let device = MTLCreateSystemDefaultDevice()

    func makeCoordinator() -> Coordinator {
        Coordinator(compositor: compositor, queue: Self.device?.makeCommandQueue())
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: Self.device)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.framebufferOnly = false
        view.autoResizeDrawable = false
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.colorPixelFormat = compositor.format.bitsPerComponent > 8 ? .rgba16Float : .bgra8Unorm
        (view.layer as? CAMetalLayer)?.colorspace = compositor.format.space
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.pending = frame
        context.coordinator.compositor = compositor
        view.drawableSize = frame.image.extent.size
        view.layer.magnificationFilter = hardPixels ? .nearest : .linear
        view.setNeedsDisplay()
    }

    @MainActor final class Coordinator: NSObject, MTKViewDelegate {
        var compositor: Compositor
        private let queue: MTLCommandQueue?
        var pending: CompositeFrame?
        /// the composite as last drawn
        private var canvas: MTLTexture?
        private var drawn: CompositeFrame?

        init(compositor: Compositor, queue: MTLCommandQueue?) {
            self.compositor = compositor
            self.queue = queue
        }

        nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        nonisolated func draw(in view: MTKView) {
            MainActor.assumeIsolated { draw(view) }
        }

        private func draw(_ view: MTKView) {
            guard let frame = pending, let drawable = view.currentDrawable,
                  let buffer = queue?.makeCommandBuffer(), let canvas = canvas(for: view) else { return }
            let extent = frame.image.extent
            // Core Image fills a texture bottom row first, so the image turns over to land upright
            let image = frame.image.oriented(.downMirrored)
            let destination = CIRenderDestination(mtlTexture: canvas, commandBuffer: buffer)
            // the layer's colour space interprets the stored values
            destination.colorSpace = nil
            if let changed = drawn.flatMap(frame.changed(since:)) {
                let rect = changed.integral.intersection(extent)
                if !rect.isEmpty { try? compositor.draw(image, in: rect, to: destination) }
            } else {
                try? compositor.draw(image, to: destination)
            }
            if let blit = buffer.makeBlitCommandEncoder() {
                blit.copy(from: canvas, to: drawable.texture)
                blit.endEncoding()
            }
            buffer.present(drawable)
            buffer.commit()
            drawn = frame
        }

        /// the texture holding the composite, made again when the size or format changes
        private func canvas(for view: MTKView) -> MTLTexture? {
            let width = Int(view.drawableSize.width), height = Int(view.drawableSize.height)
            if let canvas, canvas.width == width, canvas.height == height,
               canvas.pixelFormat == view.colorPixelFormat { return canvas }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: view.colorPixelFormat, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
            descriptor.storageMode = .private
            canvas = view.device?.makeTexture(descriptor: descriptor)
            drawn = nil
            return canvas
        }
    }
}

extension PaintSurface {
    /// the layer's pixels, with any floating pixels and preview drawn over them, for the compositor
    var encoded: CIImage {
        guard let preview else { return pixels }
        let base = pixels
        let blended = Compositor.blend(preview.source, onto: base, mode: preview.mode, opacity: preview.opacity,
                                       lockAlpha: preview.alphaLocked)
        guard let mask = preview.mask else { return blended }
        return blended.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask])
    }

    private var pixels: CIImage {
        // texture rows start at the top; Core Image's origin is the bottom left
        let image = texture.flatMap { CIImage(mtlTexture: $0, options: [.colorSpace: NSNull()])?.oriented(.downMirrored) }
            ?? CIImage(encoded: snapshot)
        guard let floating else { return image }
        let box = floating.box
        let width = CGFloat(floating.image.width), height = CGFloat(floating.image.height)
        // the box is in top-left image coordinates; Core Image's origin is bottom left
        let placed = CIImage(encoded: floating.image).transformed(by: CGAffineTransform.identity
            .translatedBy(x: box.rect.midX, y: size.height - box.rect.midY)
            .scaledBy(x: box.rect.width / width * (box.flipX ? -1 : 1),
                      y: box.rect.height / height * (box.flipY ? -1 : 1))
            .translatedBy(x: -width / 2, y: -height / 2))
        return placed.composited(over: image)
    }
}
