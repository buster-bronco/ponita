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
    public var children: [Layer]?

}