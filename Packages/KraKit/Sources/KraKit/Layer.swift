import Foundation

public struct Layer : Identifiable {
    public enum Kind : String {
        case paint = "paintlayer"
        case group = "grouplayer"
        case generator = "generatorlayer"
        case adjustment = "adjustmentlayer"
        case clone = "clonelayer"
        case file = "filelayer"
        case shape = "shapelayer"
    }

    public let id: UUID
    public var name: String
    public var visible: Bool
    public let kind: Kind
    public var opacity: UInt8
    public var children: [Layer]?

}