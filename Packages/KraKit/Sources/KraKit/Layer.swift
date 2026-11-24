import Foundation

public struct Layer : Identifiable {
    public static let maxOpacity: UInt8 = .max

    public enum Kind : String {
        case paint = "paintlayer"
        case group = "grouplayer"
        case generator = "generatorlayer"
        case adjustment = "adjustmentlayer"
        case clone = "clonelayer"
        case file = "filelayer"
        case shape = "shapelayer"
    }

    /// Krita's layer colour label; the raw value is maindoc.xml's `colorlabel` index.
    public enum ColorLabel : Int, CaseIterable, Identifiable {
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
    public var children: [Layer]?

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
