import SwiftUI
import ImageIO
import KraKit

/// A document's layers with the pixels needed to draw them and paint on them.
@MainActor
struct LayerStack {
    let size: CGSize
    /// how new layers and keyframes store pixels, following the image's colorspace
    let format: SurfaceFormat
    var layers: [Layer]
    /// nil until a timeline is started
    var animation: KraKit.Animation?
    /// Pixels of each paint layer that could be decoded.
    /// An animated layer's entry is the keyframe showing at the time last passed to `seek`.
    private(set) var surfaces: [Layer.ID: PaintSurface]
    /// Every keyframe's pixels of each animated paint layer, by frame entry, so clones share one.
    private(set) var frames: [Layer.ID: [String: PaintSurface]]

    /// a file's layer tree and decoded pixels, before any surface is made
    struct Decoded: Sendable {
        let document: KraDocument
        let images: [Layer.ID: CGImage]
        /// by frame entry
        let frames: [Layer.ID: [String: CGImage]]
        let space: CGColorSpace?
        /// mergedimage.png of a file KraKit can't save, whose layers don't decode
        let preview: CGImage?
    }

    nonisolated static func decode(_ url: URL) throws -> Decoded {
        let kra = try KraArchive(url: url)
        let doc = try kra.document()
        var images: [Layer.ID: CGImage] = [:]
        var frames: [Layer.ID: [String: CGImage]] = [:]

        func load(_ layers: [Layer]) {
            for layer in layers {
                switch layer.kind {
                case .paint:
                    if let keyframes = layer.keyframes {
                        var entries: [String: CGImage] = [:]
                        for keyframe in keyframes where entries[keyframe.frame] == nil {
                            entries[keyframe.frame] = try? kra.image(of: layer, in: doc, keyframe: keyframe)
                        }
                        frames[layer.id] = entries
                    } else if let image = try? kra.image(of: layer, in: doc) {
                        images[layer.id] = image
                    }
                case .group:
                    load(layer.children ?? [])
                default:
                    break
                }
            }
        }
        load(doc.layers)
        let preview = doc.unwritableColorSpace == nil ? nil
            : (try? kra.data(at: "mergedimage.png"))
                .flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        return Decoded(document: doc, images: images, frames: frames, space: kra.colorSpace(of: doc),
                       preview: preview)
    }

    init(_ decoded: Decoded) {
        let doc = decoded.document
        self.size = CGSize(width: doc.width, height: doc.height)
        self.format = PixelFormat(colorSpace: doc.colorSpace).flatMap { pixels in
            decoded.space.map {
                SurfaceFormat(bitsPerComponent: pixels.bitsPerComponent, isFloat: pixels.isFloat, space: $0)
            }
        } ?? .standard
        self.layers = doc.layers
        self.surfaces = decoded.images.compactMapValues { PaintSurface(image: $0) }
        self.frames = decoded.frames.mapValues { $0.compactMapValues { PaintSurface(image: $0) } }
        self.animation = doc.animation ?? (frames.isEmpty ? nil : .kritaDefault)
        seek(to: animation?.currentTime ?? 0)
    }

    /// Shows each animated layer's keyframe at `time`; one before its first keyframe shows nothing.
    mutating func seek(to time: Int) {
        guard !frames.isEmpty else { return }
        for layer in layers.flattened {
            guard let entries = frames[layer.id] else { continue }
            surfaces[layer.id] = layer.keyframes?.active(at: time).flatMap { entries[$0.frame] }
        }
    }

    /// pixels of paint layer `id`'s keyframe at `time`, adding that keyframe if there isn't one
    /// a static layer becomes animated first: its pixels a keyframe at frame 0 under the layer's own
    /// entry name, as a first keyframe's is in .kra. a new keyframe starts blank, or as a copy of the
    /// one showing when `copying`
    @discardableResult
    mutating func addKeyframe(on id: Layer.ID, at time: Int, copying: Bool) -> PaintSurface? {
        guard var layer = layers.layer(id: id), layer.kind == .paint else { return nil }
        var entries = frames[id] ?? [:]
        var keyframes = layer.keyframes ?? []
        if keyframes.isEmpty {
            keyframes = [Layer.Keyframe(time: 0, frame: layer.filename, x: layer.x, y: layer.y)]
            entries[layer.filename] = surfaces[id] ?? PaintSurface(size: size, format: format)
        }
        if let key = keyframes.first(where: { $0.time == time }), let surface = entries[key.frame] {
            layer.keyframes = keyframes
            layers.replace(layer)
            frames[id] = entries
            seek(to: time)
            return surface
        }
        let prefix = layer.filename + ".f"
        let next = (entries.keys.compactMap { $0.hasPrefix(prefix) ? Int($0.dropFirst(prefix.count)) : nil }.max() ?? 0) + 1
        let name = prefix + String(next)
        let shown = keyframes.active(at: time).flatMap { entries[$0.frame] }
        guard let surface = copying ? shown.map({ PaintSurface(image: $0.snapshot, format: $0.format) }) ?? PaintSurface(size: size, format: format)
                                    : PaintSurface(size: size, format: format) else { return nil }
        keyframes.append(Layer.Keyframe(time: time, frame: name, x: layer.x, y: layer.y))
        keyframes.sort { $0.time < $1.time }
        layer.keyframes = keyframes
        layers.replace(layer)
        entries[name] = surface
        frames[id] = entries
        seek(to: time)
        return surface
    }

    /// whether layer `id` has a keyframe of its own at `time`
    func hasKeyframe(on id: Layer.ID, at time: Int) -> Bool {
        layers.layer(id: id)?.keyframes?.contains { $0.time == time } ?? false
    }

    /// `layers`, or every layer, drawn together at canvas size
    func render(_ layers: [Layer]? = nil) -> CGImage? {
        let renderer = ImageRenderer(content: LayerStackView(layers: layers ?? self.layers, stack: self)
            .compositingGroup()
            .frame(width: size.width, height: size.height))
        renderer.scale = 1
        return renderer.cgImage
    }

    /// every paint layer's surfaces, by layer filename or keyframe frame
    var entries: [String: PaintSurface] {
        var entries: [String: PaintSurface] = [:]
        for layer in layers.flattened where layer.kind == .paint {
            if let frames = frames[layer.id] {
                entries.merge(frames) { first, _ in first }
            } else if let surface = surfaces[layer.id] {
                entries[layer.filename] = surface
            }
        }
        return entries
    }

    /// Times holding a keyframe on any layer.
    var keyframeTimes: Set<Int> {
        Set(layers.flattened.flatMap { $0.keyframes?.map(\.time) ?? [] })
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
            surfaces[layer.id] = PaintSurface(size: size, format: format)
        }
        let placed = id.map { layers.insert(layer, at: .above($0)) } ?? false
        if !placed { layers.insert(layer, at: 0) }
        return layer.id
    }

    /// takes layer `id` out of the stack along with everything inside it, pixels included
    mutating func remove(_ id: Layer.ID) {
        var pending = layers.layer(id: id).map { [$0] } ?? []
        while let layer = pending.popLast() {
            surfaces[layer.id] = nil
            frames[layer.id] = nil
            pending += layer.children ?? []
        }
        layers.remove(id)
    }
}

/// a slot in the layer tree, relative to a layer already there
enum LayerPlacement: Equatable {
    case above(Layer.ID)
    case below(Layer.ID)
    /// top of a group's children
    case into(Layer.ID)

    var target: Layer.ID {
        switch self {
        case .above(let id), .below(let id), .into(let id): id
        }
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

    /// puts `layer` at `place`; false if its layer isn't in the tree, or `into` names a non-group
    mutating func insert(_ layer: Layer, at place: LayerPlacement) -> Bool {
        for i in indices {
            if self[i].id == place.target {
                switch place {
                // top of stack first, so above is the same index
                case .above: insert(layer, at: i)
                case .below: insert(layer, at: i + 1)
                case .into:
                    guard self[i].kind == .group else { return false }
                    self[i].children = [layer] + (self[i].children ?? [])
                }
                return true
            }
            if self[i].children?.insert(layer, at: place) == true { return true }
        }
        return false
    }

    /// takes layer `id` out and puts it back at `place`
    /// false and unchanged if `place` is the layer itself or inside it
    @discardableResult
    mutating func move(_ id: Layer.ID, to place: LayerPlacement) -> Bool {
        guard place.target != id, ancestors(of: place.target)?.contains(id) == false,
              let layer = layer(id: id) else { return false }
        var moved = self
        moved.remove(id)
        guard moved.insert(layer, at: place) else { return false }
        self = moved
        return true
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

extension EnvironmentValues {
    /// image pixels draw as hard squares, as Krita shows them from 200%
    @Entry var hardPixels = false
}

/// Its own view so a stroke only redraws the layer being painted.
private struct SurfaceImage: View {
    let surface: PaintSurface
    @Environment(\.hardPixels) private var hardPixels

    var body: some View {
        if let floating = surface.floating {
            // one image, so the layer's opacity and blend treat the floating pixels as its own
            Canvas { context, size in
                context.draw(Image(decorative: surface.snapshot, scale: 1),
                             in: CGRect(origin: .zero, size: size))
                let rect = floating.box.rect.applying(
                    CGAffineTransform(scaleX: size.width / surface.size.width,
                                      y: size.height / surface.size.height))
                context.translateBy(x: rect.midX, y: rect.midY)
                context.scaleBy(x: floating.box.flipX ? -1 : 1, y: floating.box.flipY ? -1 : 1)
                context.draw(Image(decorative: floating.image, scale: 1),
                             in: CGRect(x: -rect.width / 2, y: -rect.height / 2,
                                        width: rect.width, height: rect.height))
            }
        } else {
            Image(decorative: surface.snapshot, scale: 1)
                .interpolation(hardPixels ? .none : .medium)
                .resizable()
        }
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
