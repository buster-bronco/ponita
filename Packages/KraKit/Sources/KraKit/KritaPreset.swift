import AEXML
import Foundation

/// A Krita paint preset (.kpp). The file is a PNG preview; the preset itself is
/// XML in a compressed `preset` text chunk, a flat list of `<param>`s named after
/// Krita's option ids (`SizeSensor`, `PressureSize`, `brush_definition`, …).
///
/// This stays in Krita's terms; turning it into a brush is the app's job.
public struct KritaPreset: Sendable {
    public enum ParseError: Error, Equatable {
        case notAPNG
        case missingPresetChunk
        case malformedXML
    }

    /// Name stored in the preset; Krita shows it with `_` as spaces.
    public let name: String
    /// Paint engine id: "paintbrush" (pixel), "colorsmudge", …
    public let paintop: String
    /// Preset format version from the `version` chunk, e.g. "5.0".
    public let version: String?
    /// Every `<param>` by name, as Krita wrote it.
    public let params: [String: String]
    /// Files the preset carries inline (brush tips), by filename.
    public let embeddedResources: [String: Data]
    /// The .kpp file itself: a PNG preview of the brush.
    public let thumbnail: Data

    public init(data: Data) throws {
        let texts = try pngTextChunks(data)
        guard let xml = texts["preset"] else { throw ParseError.missingPresetChunk }
        guard let doc = try? AEXMLDocument(xml: unwrapCDATA(xml)), doc.root.name == "Preset"
        else { throw ParseError.malformedXML }

        let root = doc.root
        name = root.attributes["name"] ?? ""
        paintop = root.attributes["paintopid"] ?? ""
        version = texts["version"]
        thumbnail = data

        var params: [String: String] = [:]
        for param in root.children where param.name == "param" {
            guard let key = param.attributes["name"] else { continue }
            params[key] = param.value ?? ""
        }
        self.params = params

        var resources: [String: Data] = [:]
        for resource in root["resources"].children where resource.name == "resource" {
            guard let filename = resource.attributes["filename"],
                  let bytes = resource.value.flatMap({ Data(base64Encoded: $0, options: .ignoreUnknownCharacters) })
            else { continue }
            resources[filename] = bytes
        }
        embeddedResources = resources
    }

    // MARK: Raw params

    public func string(_ key: String) -> String? {
        params[key]
    }

    public func bool(_ key: String) -> Bool? {
        params[key].map { $0 == "true" || $0 == "1" }
    }

    public func double(_ key: String) -> Double? {
        params[key].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// A param whose value is itself an XML document (sensors, `brush_definition`).
    private func element(_ key: String) -> AEXMLElement? {
        guard let text = params[key], let doc = try? AEXMLDocument(xml: text) else { return nil }
        return doc.root
    }

    // MARK: Brush tip

    /// The dab shape, from `brush_definition`. Nil if the preset has none.
    public var brushTip: BrushTip? {
        guard let brush = element("brush_definition"), brush.name == "Brush" else { return nil }
        let a = brush.attributes
        let type = a["type"] ?? ""
        let shape: BrushTip.Shape
        switch type {
        case "auto_brush":
            let m = brush["MaskGenerator"].attributes
            shape = .auto(MaskGenerator(
                shape: m["type"] ?? "circle",
                falloff: m["id"] ?? "default",
                diameter: attr(m["diameter"], 1),
                ratio: attr(m["ratio"], 1),
                horizontalFade: attr(m["hfade"], 1),
                verticalFade: attr(m["vfade"], 1),
                spikes: m["spikes"].flatMap(Int.init) ?? 2,
                antialiasEdges: m["antialiasEdges"] == "1",
                softnessCurve: m["softness_curve"].flatMap(KritaCurve.init(string:))))
        case "png_brush", "gbr_brush":
            shape = .image(
                filename: a["filename"] ?? "",
                scale: attr(a["scale"], 1),
                colorAsMask: a["ColorAsMask"] == "1")
        default:
            shape = .unsupported(type)
        }
        return BrushTip(
            shape: shape,
            spacing: attr(a["spacing"], 0.1),
            useAutoSpacing: a["useAutoSpacing"] == "1",
            autoSpacingCoeff: attr(a["autoSpacingCoeff"], 1),
            angle: attr(a["angle"], 0),
            density: attr(a["density"], 1),
            randomness: attr(a["randomness"], 0))
    }

    /// Bytes of a tip image the preset names: embedded first, then the bundle's `brushes/`.
    public func tipImage(in bundle: KritaBundle?) -> Data? {
        guard case .image(let filename, _, _) = brushTip?.shape else { return nil }
        return embeddedResources[filename] ?? bundle?.resource(type: "brushes", filename: filename)
    }

    // MARK: Sensor-driven options

    /// One of Krita's sensor-driven options by id: "Size", "Opacity", "Flow",
    /// "Rotation", "Ratio", "Scatter", "Spacing", "SmudgeRate", "ColorRate",
    /// "Texture/Strength/", … Nil when the preset stores nothing for it.
    public func curveOption(_ id: String) -> CurveOption? {
        let switchKey = "Pressure" + id  // e.g. "PressureSize"; the rest are "Size…"
        let suffixes = ["Sensor", "Value", "UseCurve", "UseSameCurve", "commonCurve", "curveMode"]
        guard params[switchKey] != nil || suffixes.contains(where: { params[id + $0] != nil })
        else { return nil }

        return CurveOption(
            id: id,
            isChecked: bool(switchKey),
            strength: double(id + "Value") ?? 1,
            useCurve: bool(id + "UseCurve") ?? true,
            useSameCurve: bool(id + "UseSameCurve") ?? true,
            commonCurve: params[id + "commonCurve"].flatMap(KritaCurve.init(string:)),
            sensors: element(id + "Sensor").map(parseSensors) ?? [],
            curveMode: params[id + "curveMode"].flatMap(Int.init) ?? 0)
    }

    // MARK: Texture

    /// The grain texture (`Texture/Pattern/*`). Nil if the preset has no texture settings.
    public var texture: TextureOption? {
        let p = "Texture/Pattern/"
        guard let enabled = bool(p + "Enabled") else { return nil }
        return TextureOption(
            isEnabled: enabled,
            patternName: string(p + "Name") ?? "",
            pattern: params[p + "Pattern"].flatMap(decodePattern),
            scale: double(p + "Scale") ?? 1,
            strength: double(p + "Strength") ?? 1,
            brightness: double(p + "Brightness") ?? 0,
            contrast: double(p + "Contrast") ?? 1,
            invert: bool(p + "Invert") ?? false,
            cutoffLeft: params[p + "CutoffLeft"].flatMap(Int.init) ?? 0,
            cutoffRight: params[p + "CutoffRight"].flatMap(Int.init) ?? 255,
            cutoffPolicy: params[p + "CutoffPolicy"].flatMap(Int.init) ?? 0,
            offsetX: params[p + "OffsetX"].flatMap(Int.init) ?? 0,
            offsetY: params[p + "OffsetY"].flatMap(Int.init) ?? 0,
            maximumOffsetX: params[p + "MaximumOffsetX"].flatMap(Int.init) ?? 0,
            maximumOffsetY: params[p + "MaximumOffsetY"].flatMap(Int.init) ?? 0,
            randomOffsetX: bool(p + "isRandomOffsetX") ?? false,
            randomOffsetY: bool(p + "isRandomOffsetY") ?? false,
            mode: params[p + "TexturingMode"].flatMap(Int.init) ?? 0,
            neutralPoint: double(p + "NeutralPoint") ?? 0.5,
            softTexturing: bool(p + "UseSoftTexturing") ?? false,
            autoInvertOnErase: bool(p + "AutoInvertOnErase") ?? false)
    }
}

// MARK: - Value types

/// A preset's dab shape and spacing (`brush_definition`).
public struct BrushTip: Sendable, Equatable {
    public enum Shape: Sendable, Equatable {
        /// Generated mask (`auto_brush`).
        case auto(MaskGenerator)
        /// Bitmap tip, embedded in the preset or under the bundle's `brushes/`.
        case image(filename: String, scale: Double, colorAsMask: Bool)
        /// A tip type not decoded yet, by Krita's type name.
        case unsupported(String)
    }

    public let shape: Shape
    /// Gap between dabs as a fraction of dab size.
    public let spacing: Double
    public let useAutoSpacing: Bool
    public let autoSpacingCoeff: Double
    /// Radians.
    public let angle: Double
    public let density: Double
    public let randomness: Double
}

/// Krita's generated tip (`MaskGenerator` inside an `auto_brush`).
public struct MaskGenerator: Sendable, Equatable {
    /// "circle" or "rect".
    public let shape: String
    /// "default" (fade by hfade/vfade), "gauss" or "soft" (curve).
    public let falloff: String
    /// Pixels.
    public let diameter: Double
    /// Height over width.
    public let ratio: Double
    public let horizontalFade: Double
    public let verticalFade: Double
    public let spikes: Int
    public let antialiasEdges: Bool
    /// coverage from centre to rim, stored by "soft" tips
    public let softnessCurve: KritaCurve?
}

/// A sensor-driven option ("Size", "Opacity", "Rotation", …).
public struct CurveOption: Sendable, Equatable {
    public let id: String
    /// The `Pressure<id>` switch. Nil when the preset has none, which is how
    /// Krita stores options that are always on (Opacity and Flow in the pixel engine).
    public let isChecked: Bool?
    /// 0…1 (`<id>Value`).
    public let strength: Double
    /// When false the sensors are ignored and only `strength` applies.
    public let useCurve: Bool
    /// When true every sensor uses `commonCurve` (if stored) instead of its own.
    public let useSameCurve: Bool
    public let commonCurve: KritaCurve?
    public let sensors: [KritaSensor]
    /// How several sensors combine: 0 multiply, 1 add, 2 max, 3 min, 4 difference.
    public let curveMode: Int

    /// The curve a sensor actually uses.
    public func curve(for sensor: KritaSensor) -> KritaCurve {
        (useSameCurve ? commonCurve : nil) ?? sensor.curve ?? .linear
    }
}

/// One input feeding a `CurveOption`.
public struct KritaSensor: Sendable, Equatable {
    /// Krita's sensor id: "pressure", "declination" (tilt), "ascension" (tilt
    /// direction), "drawingangle", "speed", "distance", "time", "fuzzy", "rotation", …
    public let id: String
    /// Nil means Krita's default, linear.
    public let curve: KritaCurve?
    /// Sensor-specific settings, e.g. `lockedAngleMode` for drawingangle.
    public let settings: [String: String]
}

/// Control points of a Krita curve, from its `x,y;x,y;` string form.
/// Krita draws a spline through these; interpolating is left to the app.
public struct KritaCurve: Sendable, Equatable {
    public struct Point: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// Sorted by x.
    public let points: [Point]

    public static let linear = KritaCurve(points: [Point(x: 0, y: 0), Point(x: 1, y: 1)])

    public init(points: [Point]) {
        self.points = points.sorted { $0.x < $1.x }
    }

    /// Nil when fewer than two points parse.
    public init?(string: String) {
        let points = string.split(separator: ";").compactMap { pair -> Point? in
            let xy = pair.split(separator: ",")
            guard xy.count >= 2,
                  let x = Double(xy[0].trimmingCharacters(in: .whitespaces)),
                  let y = Double(xy[1].trimmingCharacters(in: .whitespaces))
            else { return nil }
            return Point(x: x, y: y)
        }
        guard points.count >= 2 else { return nil }
        self.init(points: points)
    }
}

/// Grain texture settings (`Texture/Pattern/*`). Its strength dynamics are the
/// separate `curveOption("Texture/Strength/")`.
public struct TextureOption: Sendable, Equatable {
    public let isEnabled: Bool
    public let patternName: String
    /// Pattern image (PNG), when the preset embeds one.
    public let pattern: Data?
    public let scale: Double
    public let strength: Double
    public let brightness: Double
    public let contrast: Double
    public let invert: Bool
    public let cutoffLeft: Int
    public let cutoffRight: Int
    public let cutoffPolicy: Int
    public let offsetX: Int
    public let offsetY: Int
    public let maximumOffsetX: Int
    public let maximumOffsetY: Int
    public let randomOffsetX: Bool
    public let randomOffsetY: Bool
    /// Krita's texturing mode; 0 is multiply.
    public let mode: Int
    /// the grain value that stays mid-gray
    public let neutralPoint: Double
    public let softTexturing: Bool
    public let autoInvertOnErase: Bool
}

// MARK: - Parsing helpers

private func attr(_ text: String?, _ fallback: Double) -> Double {
    text.flatMap(Double.init) ?? fallback
}

/// `<params id="pressure"><curve>…</curve></params>`, or several sensors as
/// `<params id="sensorslist"><ChildSensor id="…"><curve>…</curve></ChildSensor>…`.
private func parseSensors(_ params: AEXMLElement) -> [KritaSensor] {
    let nodes = params.attributes["id"] == "sensorslist"
        ? params.children.filter { $0.name == "ChildSensor" }
        : [params]
    return nodes.compactMap { node in
        guard let id = node.attributes["id"] else { return nil }
        var settings = node.attributes
        settings["id"] = nil
        let curve = node.children.first { $0.name == "curve" }?.value.flatMap(KritaCurve.init(string:))
        return KritaSensor(id: id, curve: curve, settings: settings)
    }
}

/// Krita stores the pattern as base64 of the PNG's base64, so decode until it's a PNG.
private func decodePattern(_ text: String) -> Data? {
    var data = Data(base64Encoded: text, options: .ignoreUnknownCharacters)
    for _ in 0..<2 {
        guard let current = data else { return nil }
        if current.starts(with: pngSignature) { return current }
        data = Data(base64Encoded: current, options: .ignoreUnknownCharacters)
    }
    return data?.starts(with: pngSignature) == true ? data : nil
}

/// AEXML drops CDATA sections and Krita wraps every param value in one,
/// so turn them into escaped text first.
func unwrapCDATA(_ xml: String) -> String {
    var out = ""
    var rest = xml[...]
    while let open = rest.range(of: "<![CDATA["),
          let close = rest[open.upperBound...].range(of: "]]>") {
        out += rest[..<open.lowerBound]
        for c in rest[open.upperBound..<close.lowerBound] {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.append(c)
            }
        }
        rest = rest[close.upperBound...]
    }
    out += rest
    return out
}

private let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

/// Keyword → text of a PNG's tEXt, zTXt and iTXt chunks.
func pngTextChunks(_ data: Data) throws -> [String: String] {
    let bytes = [UInt8](data)
    guard bytes.starts(with: pngSignature) else { throw KritaPreset.ParseError.notAPNG }

    var texts: [String: String] = [:]
    var i = pngSignature.count
    while i + 8 <= bytes.count {
        let length = bytes[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
        let type = String(decoding: bytes[i + 4..<i + 8], as: UTF8.self)
        let start = i + 8, end = start + length
        guard end + 4 <= bytes.count else { break }  // + CRC
        if let (key, text) = textChunk(type: type, bytes[start..<end]) {
            texts[key] = text
        }
        if type == "IEND" { break }
        i = end + 4
    }
    return texts
}

private func textChunk(type: String, _ body: ArraySlice<UInt8>) -> (String, String)? {
    guard ["tEXt", "zTXt", "iTXt"].contains(type),
          let nul = body.firstIndex(of: 0)
    else { return nil }
    let key = String(decoding: body[..<nul], as: UTF8.self)
    let rest = body[(nul + 1)...]

    switch type {
    case "tEXt":
        return (key, latin1(rest))
    case "zTXt":
        // Compression method byte (0 = zlib), then the stream.
        return inflateZlib(rest.dropFirst()).map { (key, latin1($0)) }
    default:  // iTXt: flag, method, language\0, translated keyword\0, UTF-8 text
        guard rest.count >= 2 else { return nil }
        let compressed = rest[rest.startIndex] == 1
        var tail = rest.dropFirst(2)
        for _ in 0..<2 {
            guard let end = tail.firstIndex(of: 0) else { return nil }
            tail = tail[(end + 1)...]
        }
        let text = compressed ? inflateZlib(tail) : Data(tail)
        return text.map { (key, String(decoding: $0, as: UTF8.self)) }
    }
}

/// Inflates a zlib stream: 2-byte header, raw deflate, Adler-32.
private func inflateZlib(_ bytes: ArraySlice<UInt8>) -> Data? {
    guard bytes.count > 2 else { return nil }
    // NSData's .zlib is raw deflate (RFC 1951), so skip the header.
    return try? (Data(bytes.dropFirst(2)) as NSData).decompressed(using: .zlib) as Data
}

private func latin1<C: Collection<UInt8>>(_ bytes: C) -> String {
    String(bytes.map { Character(Unicode.Scalar($0)) })
}
