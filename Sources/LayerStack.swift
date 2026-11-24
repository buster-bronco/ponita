import SwiftUI
import KraKit

/// A document's layers with the pixels needed to draw them and paint on them.
@MainActor
struct LayerStack {
    let size: CGSize
    var layers: [Layer]
    /// Pixels of each paint layer that could be decoded.
    private(set) var surfaces: [Layer.ID: PaintSurface]

    init(_ kra: KraArchive) throws {
        let doc = try kra.document()
        var surfaces: [Layer.ID: PaintSurface] = [:]

        func load(_ layers: [Layer]) {
            for layer in layers {
                switch layer.kind {
                case .paint:
                    if let image = try? kra.image(of: layer, in: doc) {
                        surfaces[layer.id] = PaintSurface(image: image)
                    }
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

    /// Adds an empty layer the way Krita does: just above `id` in the same parent,
    /// or at the top of the stack when `id` is nil or missing. Returns the new layer's id.
    mutating func add(_ kind: Layer.Kind, above id: Layer.ID?, generator: Layer.Generator? = nil) -> Layer.ID {
        var layer = Layer(kind: kind, name: layers.nextName(for: kind), filename: layers.nextFilename)
        layer.generator = generator
        if kind == .paint {
            surfaces[layer.id] = PaintSurface(size: size)
        }
        if !layers.insert(layer, above: id) {
            layers.insert(layer, at: 0)
        }
        return layer.id
    }

    /// takes layer `id` out of the stack along with everything inside it, pixels included
    mutating func remove(_ id: Layer.ID) {
        var pending = layers.layer(id: id).map { [$0] } ?? []
        while let layer = pending.popLast() {
            surfaces[layer.id] = nil
            pending += layer.children ?? []
        }
        layers.remove(id)
    }
}

extension [Layer] {
    /// swaps in `layer` wherever its id is in the tree
    @discardableResult
    mutating func replace(_ layer: Layer) -> Bool {
        for i in indices {
            if self[i].id == layer.id {
                self[i] = layer
                return true
            }
            if self[i].children?.replace(layer) == true { return true }
        }
        return false
    }

    /// puts `layer` just above `id` in the same parent; false if `id` isn't in the tree
    mutating func insert(_ layer: Layer, above id: Layer.ID?) -> Bool {
        guard let id else { return false }
        for i in indices {
            if self[i].id == id {
                // top of stack first, so above is the same index
                insert(layer, at: i)
                return true
            }
            if self[i].children?.insert(layer, above: id) == true { return true }
        }
        return false
    }

    /// takes the layer with `id` out of the tree
    mutating func remove(_ id: Layer.ID) {
        removeAll { $0.id == id }
        for i in indices {
            self[i].children?.remove(id)
        }
    }

    /// groups enclosing `id`, outermost first; nil if `id` isn't in the tree
    func ancestors(of id: Layer.ID) -> [Layer.ID]? {
        for layer in self {
            if layer.id == id { return [] }
            if let path = layer.children?.ancestors(of: id) { return [layer.id] + path }
        }
        return nil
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
            if let fill = layer.generator?.color {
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
