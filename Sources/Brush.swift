import BrushKit
import CoreGraphics
import Foundation

/// the Krita preset an imported brush came from
struct BrushSource: Sendable {
    /// bundle file name, like "Essential Brushes"
    let pack: String
    /// Krita paintop id
    let engine: String
    /// the preset's own PNG
    let thumbnail: Data
    /// enabled Krita settings the engine can't paint yet
    let unsupported: [String]
}

/// the axes a .kpp scatters along; one alone follows the stroke's direction
struct ScatterAxes: OptionSet, Sendable {
    let rawValue: Int
    /// along the stroke, or across the canvas with both
    static let x = ScatterAxes(rawValue: 1)
    /// square to the stroke, or down the canvas with both
    static let y = ScatterAxes(rawValue: 2)
}

/// A brush. Eraser mode lets any brush erase with its own shape;
/// a preset whose `compositeOp` is "erase" always erases.
/// a .kpp texture: its pattern turned to grain, and what drives its strength
struct BrushTexture: Sendable {
    /// pattern file name the preset stores
    let name: String
    /// pattern scale the preset stores
    let scale: CGFloat
    let grain: Texture
    /// nil when the preset has the strength option off, which is full strength
    var strength: DabOption?
}

struct Brush: Sendable, Identifiable {
    /// Preset name; unique among presets, so it doubles as the id.
    let name: String
    var id: String { name }
    /// Diameter in image pixels at full pressure.
    var diameter: CGFloat
    /// distance between dabs
    var spacing: DabSpacing
    /// shape of one dab
    var tip: Tip
    /// each dab's size as a share of the diameter
    var size: DabOption
    /// opacity of the whole stroke, 0…1
    var opacity: CGFloat
    /// opacity of each dab, 0…1
    var dabOpacity: DabOption
    /// share of the way each dab takes a pixel toward its opacity
    var flow: DabOption
    /// each dab's turn on top of the tip's angle; nil when the preset has it off
    var rotation: DabOption? = nil
    /// how far each dab lands from the path, as a share of its longer side; nil when the preset has it off
    var scatter: DabOption? = nil
    /// directions scatter throws a dab, as the .kpp's AxisX and AxisY switches
    var scatterAxes: ScatterAxes = [.x, .y]
    /// grain that thins every dab; nil when the preset has none or the engine can't paint it
    var texture: BrushTexture? = nil
    /// Krita composite op id from the preset's `CompositeOp`; only "normal" and "erase" paint
    var compositeOp = "normal"
    /// nil for brushes not imported from a preset
    var source: BrushSource? = nil

    /// Used only if the shipped brush pack fails to load (see `BrushLibrary`).
    static let fallback = Brush(
        name: "Basic Round",
        diameter: 40,
        spacing: .relative(0.2),
        tip: .auto(AutoTip(falloff: .plain, horizontalFade: 1, verticalFade: 1, antialiased: true)),
        size: DabOption(sensors: [SensorCurve(.pressure)]),
        opacity: 1,
        dabOpacity: DabOption(sensors: [SensorCurve(.pressure)]),
        flow: DabOption()
    )
}
