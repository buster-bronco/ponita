import Foundation

public struct Layer : Identifiable, Equatable, Sendable {
    public static let maxOpacity: UInt8 = .max

    public enum Kind : String, Sendable {
        case paint = "paintlayer"
        case group = "grouplayer"
        case generator = "generatorlayer"
        case adjustment = "adjustmentlayer"
        case clone = "clonelayer"
        case file = "filelayer"
        case shape = "shapelayer"
    }

    /// Krita's layer colour label; the raw value is maindoc.xml's `colorlabel` index.
    public enum ColorLabel : Int, CaseIterable, Identifiable, Sendable {
        case none, blue, green, yellow, orange, brown, red, purple, grey

        public var id: Int { rawValue }
    }

    public var opacityFraction: Double {
        Double(opacity) / Double(Self.maxOpacity)
    }

    public let id: UUID
    public var name: String
    public var visible: Bool
    public let kind: Kind
    public var opacity: UInt8
    /// The layer that was active in Krita when the file was saved.
    public var selected: Bool
    public var locked: Bool
    /// Kra composite op id, e.g. "normal", "multiply".
    public var compositeOp: String
    /// Inherit Alpha: the layer only shows where the layers beneath it. clipping mask
    public var inheritsAlpha: Bool
    /// Alpha Lock: painting changes colour only, keeping existing transparency. Paint layers only.
    public var alphaLocked: Bool
    /// Groups only: blend children straight into what's below instead of as one image.
    public var passThrough: Bool
    public var colorLabel: ColorLabel
    /// Entry name under `<image>/layers/` holding this layer's data.
    public let filename: String
    /// Offset of the layer's pixel data from the image origin.
    public var x: Int
    public var y: Int
    /// Krita colorspace id of the layer's pixels; nil means the image's
    public var colorSpace: String?
    public var children: [Layer]?
    /// Generator layers only.
    public var generator: Generator?
    /// Animated layers only: the content channel, sorted by time. A fill layer's keyframes
    /// animate its selection mask (`.pixelselection` entries), not pixels.
    public var keyframes: [Keyframe]?

    public var isAnimated: Bool { keyframes?.isEmpty == false }
}

extension [Layer] {
    /// First selected layer in the tree, depth-first.
    public var selectedID: Layer.ID? {
        for layer in self {
            if layer.selected { return layer.id }
            if let id = layer.children?.selectedID { return id }
        }
        return nil
    }

    /// The layer with `id` anywhere in the tree.
    public func layer(id: Layer.ID) -> Layer? {
        for layer in self {
            if layer.id == id { return layer }
            if let found = layer.children?.layer(id: id) { return found }
        }
        return nil
    }

    /// Layers Krita lets you paint on: paint layers that are visible and unlocked,
    /// with every enclosing group visible and unlocked too.
    public var paintableIDs: Set<Layer.ID> {
        var ids: Set<Layer.ID> = []
        for layer in self where layer.visible && !layer.locked {
            if layer.kind == .paint { ids.insert(layer.id) }
            if let children = layer.children { ids.formUnion(children.paintableIDs) }
        }
        return ids
    }
}

extension Layer {
    /// A new empty layer with Krita's defaults: visible, opaque, normal blend, every flag off.
    public init(kind: Kind, name: String, filename: String) {
        self.init(
            id: UUID(), name: name, visible: true, kind: kind, opacity: Self.maxOpacity,
            selected: false, locked: false, compositeOp: "normal", inheritsAlpha: false,
            alphaLocked: false, passThrough: false, colorLabel: .none, filename: filename,
            x: 0, y: 0, colorSpace: nil, children: kind == .group ? [] : nil, generator: nil, keyframes: nil)
    }

    /// Krita's name prefix for a new layer of `kind`.
    public static func defaultName(for kind: Kind) -> String {
        switch kind {
        case .paint: "Paint Layer"
        case .group: "Group"
        case .generator: "Fill Layer"
        case .adjustment: "Filter Layer"
        case .clone: "Clone Layer"
        case .file: "File Layer"
        case .shape: "Vector Layer"
        }
    }
}

extension [Layer] {
    /// Every layer in the tree, depth-first.
    public var flattened: [Layer] {
        flatMap { [$0] + ($0.children?.flattened ?? []) }
    }

    /// An unused `layerN` entry name, one past the highest in the tree.
    public var nextFilename: String {
        "layer\(flattened.compactMap { Int($0.filename.trimmingPrefix("layer")) }.max().map { $0 + 1 } ?? 1)"
    }

    /// Krita-style default name for a new layer of `kind`, numbered one past the highest
    /// existing "<prefix> N" in the tree.
    public func nextName(for kind: Layer.Kind) -> String {
        let prefix = Layer.defaultName(for: kind) + " "
        let highest = flattened.compactMap { layer in
            layer.name.hasPrefix(prefix) ? Int(layer.name.dropFirst(prefix.count)) : nil
        }.max() ?? 0
        return prefix + String(highest + 1)
    }
}
