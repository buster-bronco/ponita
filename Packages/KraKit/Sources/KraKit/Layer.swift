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
}