/// Krita blend modes that BlendKit draws the way Krita does.
/// The raw value is the mode's index in the composite kernel.
public enum BlendMode: Int, CaseIterable, Sendable {
    case normal
    case erase
    case behind
    case multiply
    case screen
    case overlay
    case darken
    case lighten
    case dodge
    case burn
    case hardLight
    case softLight
    case softLightSVG
    case difference
    case exclusion
    case add
    case linearDodge
    case linearBurn
    case hue
    case saturation
    case color
    case luminize

    /// The mode for a Krita composite op id; nil when BlendKit doesn't draw it yet.
    public init?(krita id: String) {
        guard let mode = Self.allCases.first(where: { $0.kritaID == id }) else { return nil }
        self = mode
    }

    /// The composite op id .kra files store.
    public var kritaID: String {
        switch self {
        case .normal: "normal"
        case .erase: "erase"
        case .behind: "behind"
        case .multiply: "multiply"
        case .screen: "screen"
        case .overlay: "overlay"
        case .darken: "darken"
        case .lighten: "lighten"
        case .dodge: "dodge"
        case .burn: "burn"
        case .hardLight: "hard_light"
        case .softLight: "soft_light"
        case .softLightSVG: "soft_light_svg"
        case .difference: "diff"
        case .exclusion: "exclusion"
        case .add: "add"
        case .linearDodge: "linear_dodge"
        case .linearBurn: "linear_burn"
        case .hue: "hue"
        case .saturation: "saturation"
        case .color: "color"
        case .luminize: "luminize"
        }
    }
}
