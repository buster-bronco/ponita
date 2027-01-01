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
    case subtract
    case inverseSubtract
    case divide
    case grainMerge
    case grainExtract
    case hardMix
    case hardMixPhotoshop
    case hardMixSofterPhotoshop
    case hardOverlay
    case penumbraA
    case penumbraB
    case penumbraC
    case penumbraD
    case vividLight
    case linearLight
    case pinLight
    case flatLight
    case superLight
    case easyDodge
    case easyBurn
    case gammaDark
    case gammaLight
    case gammaIllumination
    case softLightPegtop
    case softLightIFS
    case darkerColor
    case lighterColor
    case incSaturation
    case decSaturation
    case incLuminosity
    case decLuminosity
    case hueHSV
    case saturationHSV
    case colorHSV
    case incSaturationHSV
    case decSaturationHSV
    case incValue
    case decValue
    case hueHSL
    case saturationHSL
    case colorHSL
    case incSaturationHSL
    case decSaturationHSL
    case lightness
    case incLightness
    case decLightness
    case hueHSI
    case saturationHSI
    case colorHSI
    case incSaturationHSI
    case decSaturationHSI
    case intensity
    case incIntensity
    case decIntensity
    case destinationIn
    case destinationAtop
    case copy
    case copyRed
    case copyGreen
    case copyBlue
    case alphaDarken
    case clear
    case plus
    case minus
    case colorize

    /// sections of Krita's blend mode menu
    public enum Category: String, CaseIterable, Sendable {
        case arithmetic = "Arithmetic"
        case darken = "Darken"
        case hsx = "HSX"
        case lighten = "Lighten"
        case misc = "Misc"
        case mix = "Mix"
        case negative = "Negative"
    }

    /// The mode for a Krita composite op id; nil when BlendKit doesn't draw it yet.
    public init?(krita id: String) {
        guard let mode = Self.allCases.first(where: { $0.kritaID == id }) else { return nil }
        self = mode
    }

    /// The composite op id .kra files store.
    public var kritaID: String { info.id }

    /// The mode's label in Krita's menu.
    public var name: String { info.name }

    public var category: Category { info.category }

    private var info: (id: String, name: String, category: Category) {
        switch self {
        case .normal: ("normal", "Normal", .mix)
        case .erase: ("erase", "Erase", .misc)
        case .behind: ("behind", "Behind", .misc)
        case .multiply: ("multiply", "Multiply", .arithmetic)
        case .screen: ("screen", "Screen", .lighten)
        case .overlay: ("overlay", "Overlay", .mix)
        case .darken: ("darken", "Darken", .darken)
        case .lighten: ("lighten", "Lighten", .lighten)
        case .dodge: ("dodge", "Color Dodge", .lighten)
        case .burn: ("burn", "Color Burn", .darken)
        case .hardLight: ("hard_light", "Hard Light", .lighten)
        case .softLight: ("soft_light", "Soft Light (Photoshop)", .lighten)
        case .softLightSVG: ("soft_light_svg", "Soft Light (SVG)", .lighten)
        case .difference: ("diff", "Difference", .negative)
        case .exclusion: ("exclusion", "Exclusion", .negative)
        case .add: ("add", "Addition", .arithmetic)
        case .linearDodge: ("linear_dodge", "Linear Dodge", .lighten)
        case .linearBurn: ("linear_burn", "Linear Burn", .darken)
        case .hue: ("hue", "Hue", .hsx)
        case .saturation: ("saturation", "Saturation", .hsx)
        case .color: ("color", "Color", .hsx)
        case .luminize: ("luminize", "Luminosity", .hsx)
        case .subtract: ("subtract", "Subtract", .arithmetic)
        case .inverseSubtract: ("inverse_subtract", "Inverse Subtract", .arithmetic)
        case .divide: ("divide", "Divide", .arithmetic)
        case .grainMerge: ("grain_merge", "Grain Merge", .mix)
        case .grainExtract: ("grain_extract", "Grain Extract", .mix)
        case .hardMix: ("hard mix", "Hard Mix", .mix)
        case .hardMixPhotoshop: ("hard_mix_photoshop", "Hard Mix (Photoshop)", .mix)
        case .hardMixSofterPhotoshop: ("hard_mix_softer_photoshop", "Hard Mix Softer (Photoshop)", .mix)
        case .hardOverlay: ("hard overlay", "Hard Overlay", .mix)
        case .penumbraA: ("penumbra a", "Penumbra A", .mix)
        case .penumbraB: ("penumbra b", "Penumbra B", .mix)
        case .penumbraC: ("penumbra c", "Penumbra C", .mix)
        case .penumbraD: ("penumbra d", "Penumbra D", .mix)
        case .vividLight: ("vivid_light", "Vivid Light", .lighten)
        case .linearLight: ("linear light", "Linear Light", .lighten)
        case .pinLight: ("pin_light", "Pin Light", .lighten)
        case .flatLight: ("flat_light", "Flat Light", .lighten)
        case .superLight: ("super_light", "Super Light", .lighten)
        case .easyDodge: ("easy dodge", "Easy Dodge", .lighten)
        case .easyBurn: ("easy burn", "Easy Burn", .darken)
        case .gammaDark: ("gamma_dark", "Gamma Dark", .darken)
        case .gammaLight: ("gamma_light", "Gamma Light", .lighten)
        case .gammaIllumination: ("gamma_illumination", "Gamma Illumination", .lighten)
        case .softLightPegtop: ("soft_light_pegtop_delphi", "Soft Light (Pegtop-Delphi)", .lighten)
        case .softLightIFS: ("soft_light_ifs_illusions", "Soft Light (IFS Illusions)", .lighten)
        case .darkerColor: ("darker color", "Darker Color", .darken)
        case .lighterColor: ("lighter color", "Lighter Color", .lighten)
        case .incSaturation: ("inc_saturation", "Increase Saturation", .hsx)
        case .decSaturation: ("dec_saturation", "Decrease Saturation", .hsx)
        case .incLuminosity: ("inc_luminosity", "Increase Luminosity", .hsx)
        case .decLuminosity: ("dec_luminosity", "Decrease Luminosity", .hsx)
        case .hueHSV: ("hue_hsv", "Hue HSV", .hsx)
        case .saturationHSV: ("saturation_hsv", "Saturation HSV", .hsx)
        case .colorHSV: ("color_hsv", "Color HSV", .hsx)
        case .incSaturationHSV: ("inc_saturation_hsv", "Increase Saturation HSV", .hsx)
        case .decSaturationHSV: ("dec_saturation_hsv", "Decrease Saturation HSV", .hsx)
        case .incValue: ("inc_value", "Increase Value", .hsx)
        case .decValue: ("dec_value", "Decrease Value", .hsx)
        case .hueHSL: ("hue_hsl", "Hue HSL", .hsx)
        case .saturationHSL: ("saturation_hsl", "Saturation HSL", .hsx)
        case .colorHSL: ("color_hsl", "Color HSL", .hsx)
        case .incSaturationHSL: ("inc_saturation_hsl", "Increase Saturation HSL", .hsx)
        case .decSaturationHSL: ("dec_saturation_hsl", "Decrease Saturation HSL", .hsx)
        case .lightness: ("lightness", "Lightness", .hsx)
        case .incLightness: ("inc_lightness", "Increase Lightness", .hsx)
        case .decLightness: ("dec_lightness", "Decrease Lightness", .hsx)
        case .hueHSI: ("hue_hsi", "Hue HSI", .hsx)
        case .saturationHSI: ("saturation_hsi", "Saturation HSI", .hsx)
        case .colorHSI: ("color_hsi", "Color HSI", .hsx)
        case .incSaturationHSI: ("inc_saturation_hsi", "Increase Saturation HSI", .hsx)
        case .decSaturationHSI: ("dec_saturation_hsi", "Decrease Saturation HSI", .hsx)
        case .intensity: ("intensity", "Intensity", .hsx)
        case .incIntensity: ("inc_intensity", "Increase Intensity", .hsx)
        case .decIntensity: ("dec_intensity", "Decrease Intensity", .hsx)
        case .destinationIn: ("destination-in", "Destination In", .misc)
        case .destinationAtop: ("destination-atop", "Destination Atop", .misc)
        case .copy: ("copy", "Copy", .misc)
        case .copyRed: ("copy_red", "Copy Red", .misc)
        case .copyGreen: ("copy_green", "Copy Green", .misc)
        case .copyBlue: ("copy_blue", "Copy Blue", .misc)
        case .alphaDarken: ("alphadarken", "Alpha Darken", .misc)
        case .clear: ("clear", "Clear", .misc)
        case .plus: ("plus", "Plus", .arithmetic)
        case .minus: ("minus", "Minus", .arithmetic)
        case .colorize: ("colorize", "Colorize", .misc)
        }
    }
}
