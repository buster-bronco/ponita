import SwiftUI
import KraKit

/// A document's layers with the pixels needed to draw them and paint on them.
@MainActor
struct LayerStack {
    let size: CGSize
    var layers: [Layer]
    /// Pixels of each paint layer that could be decoded.
    let surfaces: [Layer.ID: PaintSurface]
    /// Colour of each fill layer.
    let fills: [Layer.ID: CGColor]

    init(_ kra: KraArchive) throws {
        let doc = try kra.document()
        var surfaces: [Layer.ID: PaintSurface] = [:]
        var fills: [Layer.ID: CGColor] = [:]

        func load(_ layers: [Layer]) {
            for layer in layers {
                switch layer.kind {
                case .paint:
                    if let image = try? kra.image(of: layer, in: doc) {
                        surfaces[layer.id] = PaintSurface(image: image)
                    }
                case .generator:
                    fills[layer.id] = kra.fillColor(of: layer, in: doc)
                case .group:
                    load(layer.children ?? [])
                default:
                    break
                }
            }
        }
        load(doc.layers)

        self.size = CGSize(width: doc.width, height: doc.height)
        self.layers = doc.layers
        self.surfaces = surfaces
        self.fills = fills
    }

    /// Where a stroke on layer `id` should land, or nil if Krita wouldn't allow painting there
    /// (a group or other non-paint layer, hidden or locked, or inside a hidden or locked group).
    func paintTarget(for id: Layer.ID?) -> PaintSurface? {
        guard let id, layers.paintableIDs.contains(id) else { return nil }
        return surfaces[id]
    }

    /// Whether strokes on layer `id` must keep its existing transparency.
    func alphaLocked(_ id: Layer.ID?) -> Bool {
        id.flatMap { layers.layer(id: $0) }?.alphaLocked ?? false
    }
}

/// Draws layers bottom to top the way Krita composites them.
/// Adjustment, clone, file and shape layers aren't drawn yet.
struct LayerStackView: View {
    let layers: [Layer]
    let stack: LayerStack

    var body: some View {
        ZStack {
            // Krita lists layers top first; ZStack draws its first child at the bottom.
            ForEach(layers.reversed().filter(\.visible)) { layer in
                LayerContent(layer: layer, stack: stack)
                    .opacity(layer.opacityFraction)
                    .blendMode(layer.inheritsAlpha ? .sourceAtop : BlendMode(krita: layer.compositeOp))
            }
        }
    }
}

/// One layer's own pixels, ignoring its visibility, opacity and blend mode.
/// Also used for layer thumbnails.
struct LayerContent: View {
    let layer: Layer
    let stack: LayerStack

    var body: some View {
        switch layer.kind {
        case .paint:
            if let surface = stack.surfaces[layer.id] {
                SurfaceImage(surface: surface)
            }
        case .group:
            let children = LayerStackView(layers: layer.children ?? [], stack: stack)
            if layer.passThrough {
                children
            } else {
                // Children blend with each other first, then the group blends as one image.
                children.compositingGroup()
            }
        case .generator:
            if let fill = stack.fills[layer.id] {
                Rectangle().fill(Color(cgColor: fill))
            }
        default:
            EmptyView()
        }
    }
}

/// Its own view so a stroke only redraws the layer being painted.
private struct SurfaceImage: View {
    let surface: PaintSurface

    var body: some View {
        Image(decorative: surface.snapshot, scale: 1)
            .resizable()
    }
}

private extension BlendMode {
    /// Closest SwiftUI equivalent of a Krita composite op id; normal when there isn't one.
    init(krita op: String) {
        self = switch op {
        case "multiply": .multiply
        case "screen": .screen
        case "overlay": .overlay
        case "darken": .darken
        case "lighten": .lighten
        case "dodge": .colorDodge
        case "burn": .colorBurn
        case "hard_light": .hardLight
        case "soft_light", "soft_light_svg": .softLight
        case "diff": .difference
        case "exclusion": .exclusion
        case "hue": .hue
        case "saturation": .saturation
        case "color": .color
        case "luminize": .luminosity
        case "add": .plusLighter
        default: .normal
        }
    }
}
