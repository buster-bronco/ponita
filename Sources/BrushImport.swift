import BrushKit
import CoreGraphics
import Foundation
import ImageIO
import KraKit
import os

/// Krita presets translated into brushes. What a translation loses goes in
/// `source.unsupported`, which should shrink as the engine learns more of Krita's model.
extension Brush {
    /// Options a preset can switch on that the engine ignores today, by Krita id.
    private static let ignoredOptions = [
        "Ratio", "Spacing", "Mirror", "Softness", "Sharpness",
        "Darken", "Mix", "h", "s", "v", "Rate", "Gradient",
    ]
    /// Colorsmudge-only options. Krita keeps them in presets of other engines
    /// when a preset was converted, switched on but unused, so check the engine.
    private static let smudgeOptions = ["ColorRate", "SmudgeRate", "SmudgeRadius", "PaintThickness"]

    /// `pack` names the bundle the preset came from
    init(preset: KritaPreset, bundle: KritaBundle?, pack: String) {
        var lost: [String] = []

        if preset.paintop != "paintbrush" {
            lost.append("engine \(preset.paintop), painted as a pixel brush")
        }

        // Tip
        var diameter: CGFloat = 20
        var brushTip = Brush.fallback.tip
        let tip = preset.brushTip
        switch tip?.shape {
        case .auto(let mask):
            diameter = mask.diameter
            let falloff: AutoTip.Falloff = switch mask.falloff {
            case "gauss": .gauss
            case "soft": .curve(Curve(points:(mask.softnessCurve ?? .linear).points.map { CGPoint(x: $0.x, y: $0.y) }))
            default: .plain
            }
            let rectangle = mask.shape == "rect"
            brushTip = .auto(AutoTip(shape: rectangle && falloff == .plain ? .rectangle : .ellipse, falloff: falloff,
                                     horizontalFade: mask.horizontalFade, verticalFade: mask.verticalFade,
                                     antialiased: mask.antialiasEdges, ratio: mask.ratio,
                                     angle: tip?.angle ?? 0, density: tip?.density ?? 1))
            if rectangle, falloff != .plain { lost.append("rectangle tip with \(mask.falloff) falloff, drawn as an ellipse") }
            if mask.spikes != 2 { lost.append("tip spikes \(mask.spikes)") }
            if let tip, tip.randomness != 0 { lost.append("tip randomness \(tip.randomness)") }
        case .image(let filename, let scale, let colorAsMask):
            guard let data = preset.tipImage(in: bundle),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8,
                                          bytesPerRow: picture.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let bytes = context.data
            else {
                diameter = 20 * scale
                lost.append("image tip \(filename), drawn as a round tip")
                break
            }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
            let pixels = UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self),
                                             count: picture.width * picture.height * 4)
            var coverage = [Float](repeating: 0, count: picture.width * picture.height)
            var hasColour = false
            for index in coverage.indices {
                let red = pixels[index * 4], green = pixels[index * 4 + 1], blue = pixels[index * 4 + 2]
                let alpha = pixels[index * 4 + 3]
                // darkness of the premultiplied pixel
                coverage[index] = Float(alpha - min(red, alpha)) / Float(UInt8.max)
                if red != green || green != blue { hasColour = true }
            }
            diameter = CGFloat(max(picture.width, picture.height)) * scale
            brushTip = .image(ImageTip(width: picture.width, height: picture.height, coverage: coverage,
                                       angle: tip?.angle ?? 0))
            if hasColour, !colorAsMask { lost.append("tip picture has colour, painted as a mask") }
        case .unsupported(let type):
            lost.append("tip type \(type)")
        case nil:
            lost.append("no brush_definition")
        }

        let size = Self.option(preset.curveOption("Size"), lost: &lost) ?? DabOption()
        let opacityOption = preset.curveOption("Opacity")
        var dabOpacity = Self.option(opacityOption, alwaysOn: true, lost: &lost) ?? DabOption()
        // the whole stroke carries opacity's strength
        dabOpacity.strength = 1
        let flow = Self.option(preset.curveOption("Flow"), alwaysOn: true, lost: &lost) ?? DabOption()
        let rotationOption = preset.curveOption("Rotation")
        var rotation = Self.option(rotationOption, lost: &lost)
        // a rotation that follows only sensors the engine lacks stays off
        if let rotationOption, rotationOption.useCurve, !rotationOption.sensors.isEmpty, rotation?.sensors.isEmpty == true {
            rotation = nil
        }
        var scatter = Self.option(preset.curveOption("Scatter"), lost: &lost)
        scatter?.range = Self.scatterRange
        // presets from old versions keep the amount under another key
        if preset.double("ScatterValue") == nil, let amount = preset.double("Scattering/Amount") {
            scatter?.strength = amount
        }
        var scatterAxes: ScatterAxes = []
        if preset.bool("Scattering/AxisX") ?? true { scatterAxes.insert(.x) }
        if preset.bool("Scattering/AxisY") ?? true { scatterAxes.insert(.y) }
        if scatterAxes.isEmpty { scatter = nil }

        let engineOptions = Self.ignoredOptions + (preset.paintop == "colorsmudge" ? Self.smudgeOptions : [])
        for id in engineOptions {
            guard let option = preset.curveOption(id), option.isChecked == true else { continue }
            let sensors = option.useCurve ? option.sensors.map(\.id).joined(separator: "+") : "fixed"
            lost.append("\(id) (\(sensors))")
        }
        var texture: BrushTexture?
        if let option = preset.texture, option.isEnabled {
            let mode: Texture.Mode? = switch option.mode {
            case 0: .multiply
            case 1: .subtract
            default: nil
            }
            let cutoffRange = Float(option.cutoffLeft) / 255...Float(max(option.cutoffLeft, option.cutoffRight)) / 255
            let cutoff: Texture.Cutoff? = switch option.cutoffPolicy {
            case 1: .clear(cutoffRange)
            case 2: .fill(cutoffRange)
            default: nil
            }
            if preset.paintop != "paintbrush" {
                // Texture strength has its own switch, but only means anything with texture on.
                let sensors = preset.curveOption("Texture/Strength/")?.sensors.map(\.id) ?? []
                lost.append("grain texture \(option.patternName), strength from \(sensors.isEmpty ? "nothing" : sensors.joined(separator: "+"))")
            } else if mode == nil {
                lost.append("grain texture \(option.patternName) in mode \(option.mode)")
            } else if option.autoInvertOnErase {
                lost.append("grain texture \(option.patternName) inverting on erase")
            } else if let mode,
                      let data = option.pattern,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8,
                                              bytesPerRow: picture.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let bytes = context.data {
                context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
                let pixels = UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self),
                                                 count: picture.width * picture.height * 4)
                // gray of the premultiplied pixel, with see-through counted as white
                let tone = (0..<picture.width * picture.height).map { index in
                    let gray = (11 * Float(pixels[index * 4]) + 16 * Float(pixels[index * 4 + 1])
                        + 5 * Float(pixels[index * 4 + 2])) / 32
                    return (gray + Float(UInt8.max - pixels[index * 4 + 3])) / Float(UInt8.max)
                }
                if cutoff != nil, option.cutoffLeft > option.cutoffRight { lost.append("texture cutoff \(option.cutoffLeft) above \(option.cutoffRight)") }
                let grain = Texture(
                    width: picture.width, height: picture.height, tone: tone, scale: CGFloat(option.scale),
                    brightness: Float(option.brightness), contrast: Float(option.contrast), invert: option.invert,
                    neutralPoint: Float(option.neutralPoint), cutoff: cutoff, mode: mode, soft: option.softTexturing,
                    offset: (option.randomOffsetX ? nil : option.offsetX, option.randomOffsetY ? nil : option.offsetY))
                texture = BrushTexture(name: option.patternName, scale: CGFloat(option.scale), grain: grain,
                                       strength: Self.option(preset.curveOption("Texture/Strength/"), lost: &lost))
            } else {
                lost.append("grain texture \(option.patternName) with no pattern picture")
            }
        }
        let compositeOp = preset.string("CompositeOp") ?? "normal"
        if !["normal", "erase"].contains(compositeOp) { lost.append("blend mode \(compositeOp)") }
        if preset.bool("PaintOpSettings/isAirbrushing") == true { lost.append("airbrush") }
        if preset.bool("MaskingBrush/Enabled") == true { lost.append("masking brush") }

        self.init(
            name: preset.name.replacingOccurrences(of: "_", with: " "),
            diameter: max(diameter, 1),
            spacing: tip.map { $0.useAutoSpacing ? .auto(coefficient: $0.autoSpacingCoeff) : .relative($0.spacing) }
                ?? .relative(0.1),
            tip: brushTip,
            size: size,
            opacity: opacityOption?.strength ?? 1,
            dabOpacity: dabOpacity,
            flow: flow,
            rotation: rotation,
            scatter: scatter,
            scatterAxes: scatterAxes,
            texture: texture,
            compositeOp: compositeOp,
            source: BrushSource(pack: pack, engine: preset.paintop,
                                thumbnail: preset.thumbnail, unsupported: lost))
    }

    /// sensors the engine has, by Krita id
    private static let sensors: [String: Sensor] = ["pressure": .pressure, "ascension": .tiltDirection]

    /// a drawing angle sensor's settings; the fan step is stored in degrees
    private static func drawingAngle(_ settings: [String: String]) -> DrawingAngle {
        let fanStep = settings["fanCornersEnabled"] == "1"
            ? settings["fanCornersStep"].flatMap(Double.init).map { CGFloat($0) * .pi / 180 } : nil
        return DrawingAngle(offset: settings["angleOffset"].flatMap(Double.init).map { CGFloat($0) } ?? 0,
                            locked: settings["lockedAngleMode"] == "1", fanStep: fanStep)
    }

    /// the values Krita lets Scatter take
    private static let scatterRange: ClosedRange<CGFloat> = 0...5

    /// a preset option with the sensors the engine has, nil when it is switched off;
    /// `alwaysOn` options (Opacity, Flow) have no switch in the pixel engine
    private static func option(_ option: CurveOption?, alwaysOn: Bool = false, lost: inout [String]) -> DabOption? {
        guard let option, alwaysOn || option.isChecked == true else { return nil }
        var sensors: [SensorCurve] = []
        for sensor in option.useCurve ? option.sensors : [] {
            // the drawing angle turns dabs only
            let drawingAngle = option.id == "Rotation" && sensor.id == "drawingangle"
                ? Sensor.drawingAngle(Self.drawingAngle(sensor.settings)) : nil
            guard let known = drawingAngle ?? Self.sensors[sensor.id] else {
                lost.append("\(option.id) from \(sensor.id)")
                continue
            }
            sensors.append(SensorCurve(known, curve: Curve(
                points: option.curve(for: sensor).points.map { CGPoint(x: $0.x, y: $0.y) })))
        }
        return DabOption(strength: option.strength, sensors: sensors)
    }

}

/// Brushes offered in the picker: the Krita packs shipped in the app.
enum BrushLibrary {
    private static let log = Logger(subsystem: "com.ponita", category: "brushes")

    /// The user's own pack first, then Krita's default "★ My Favorites".
    /// Names must be unique (they're the ids); an earlier pack wins, so the
    /// user's edited copy of a default replaces Krita's.
    static let builtIn: [Brush] = {
        let packs = [
            shipped("Essential_Brushes").map { load(bundleAt: $0) } ?? [],
            shipped("Krita_4_Default_Resources").map {
                load(bundleAt: $0, tagged: KritaBundle.favoritesTag)
            } ?? [],
        ]
        var seen = Set<String>()
        let brushes = packs.joined().filter { seen.insert($0.name).inserted }
        return brushes.isEmpty ? [.fallback] : brushes
    }()

    private static func shipped(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "bundle", subdirectory: "Brushes")
    }

    /// Presets in a Krita bundle that parse, optionally only those with `tag`
    /// in the bundle's manifest; failures and losses are logged.
    static func load(bundleAt url: URL, tagged tag: String? = nil) -> [Brush] {
        do {
            let bundle = try KritaBundle(url: url)
            let pack = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
            let paths = bundle.presetPaths.filter { path in
                tag.map { bundle.tags(at: path).contains($0) } ?? true
            }
            return paths.compactMap { path in
                do {
                    let brush = Brush(preset: try bundle.preset(at: path), bundle: bundle, pack: pack)
                    if let lost = brush.source?.unsupported, !lost.isEmpty {
                        log.debug("\(brush.name, privacy: .public) loses: \(lost.joined(separator: "; "), privacy: .public)")
                    }
                    return brush
                } catch {
                    log.error("Skipped \(path, privacy: .public): \(error, privacy: .public)")
                    return nil
                }
            }
        } catch {
            log.error("Couldn't open \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            return []
        }
    }
}
