import AEXML
import Foundation

/// A stop gradient, as Krita's `KoStopGradient` keeps it: colour stops along 0…1,
/// some of which follow the foreground or background colour.
public struct KritaGradient: Equatable, Sendable {
    /// encoded sRGB channels with straight alpha, 0…1
    public struct RGBA: Equatable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double
        public var alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        public static let black = RGBA(red: 0, green: 0, blue: 0)
        public static let clear = RGBA(red: 0, green: 0, blue: 0, alpha: 0)
    }

    public struct Stop: Equatable, Sendable {
        /// KoStopGradient's stop types, in their stored order
        public enum Kind: Int, Sendable {
            case color, foreground, background
        }

        public var offset: Double
        /// the stop's own colour; a foreground or background stop keeps it for when it's baked elsewhere
        public var color: RGBA
        public var kind: Kind

        public init(offset: Double, color: RGBA, kind: Kind = .color) {
            self.offset = offset
            self.color = color
            self.kind = kind
        }
    }

    public enum ReadError: Error, Equatable {
        case notAGradient
        /// Krita treats a gradient with fewer than two stops as invalid
        case tooFewStops
        /// an embedded stop's colour isn't RGB or gray
        case unsupportedColor
    }

    public var name: String
    /// in offset order
    public var stops: [Stop]

    public init(name: String, stops: [Stop]) {
        self.name = name
        self.stops = stops
    }

    /// Krita's built-in "Foreground to Background"
    public static let foregroundToBackground = KritaGradient(name: "Foreground to Background", stops: [
        Stop(offset: 0, color: .black, kind: .foreground),
        Stop(offset: 1, color: RGBA(red: 1, green: 1, blue: 1), kind: .background),
    ])

    /// Krita's built-in "Foreground to Transparent"
    public static let foregroundToTransparent = KritaGradient(name: "Foreground to Transparent", stops: [
        Stop(offset: 0, color: .black, kind: .foreground),
        Stop(offset: 1, color: .clear),
    ])

    /// every stop turned into a colour stop, foreground and background stops taking those colours
    public func baked(foreground: RGBA, background: RGBA) -> KritaGradient {
        var gradient = self
        for index in gradient.stops.indices {
            switch gradient.stops[index].kind {
            case .color: continue
            case .foreground: gradient.stops[index].color = foreground
            case .background: gradient.stops[index].color = background
            }
            gradient.stops[index].kind = .color
        }
        return gradient
    }

    /// offsets clamped to 0…1 and never decreasing, as Krita loads them
    private static func validated(name: String, stops: [Stop]) throws(ReadError) -> KritaGradient {
        guard stops.count >= 2 else { throw .tooFewStops }
        var last = 0.0
        let ordered = stops.map { stop in
            var stop = stop
            stop.offset = max(last, min(1, stop.offset))
            last = stop.offset
            return stop
        }
        return KritaGradient(name: name, stops: ordered)
    }
}

// MARK: .svg resource

extension KritaGradient {
    private static let svgStopKinds: [String: Stop.Kind] = [
        "color-stop": .color, "foreground-stop": .foreground, "background-stop": .background,
    ]

    /// the first linear or radial gradient in a Krita gradient .svg
    public init(svg data: Data) throws(ReadError) {
        guard let doc = try? AEXMLDocument(xml: data),
              let element = Self.firstGradient(in: doc.root)
        else { throw .notAGradient }
        var stops: [Stop] = []
        for stop in element.children where stop.name == "stop" {
            var attributes = stop.attributes
            // style="stop-color:…;stop-opacity:…" stands in for the attributes
            for declaration in (attributes["style"] ?? "").split(separator: ";") {
                let pair = declaration.split(separator: ":", maxSplits: 1)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { attributes[pair[0]] = pair[1] }
            }
            guard var color = attributes["stop-color"].flatMap(Self.svgColor) else { continue }
            color.alpha = attributes["stop-opacity"].flatMap(Double.init) ?? 1
            let offset = attributes["offset"].flatMap(Self.svgNumber) ?? 0
            let kind = attributes["krita:stop-type"].flatMap { Self.svgStopKinds[$0] } ?? .color
            stops.append(Stop(offset: offset, color: color, kind: kind))
        }
        self = try Self.validated(name: element.attributes["id"] ?? "", stops: stops)
    }

    /// the gradient as Krita writes a gradient .svg
    public var svg: Data {
        let doc = AEXMLDocument()
        let root = doc.addChild(name: "svg", attributes: [
            "xmlns": "http://www.w3.org/2000/svg",
            "xmlns:krita": "http://krita.org/namespaces/svg/krita",
        ])
        let gradient = root.addChild(name: "linearGradient", attributes: [
            "id": name, "gradientUnits": "objectBoundingBox", "spreadMethod": "pad",
        ])
        for stop in stops {
            let kind = Self.svgStopKinds.first { $0.value == stop.kind }?.key ?? "color-stop"
            gradient.addChild(name: "stop", attributes: [
                "stop-color": Self.hex(stop.color),
                "offset": String(stop.offset),
                "stop-opacity": String(stop.color.alpha),
                "krita:stop-type": kind,
            ])
        }
        return Data(doc.xml.utf8)
    }

    private static func firstGradient(in element: AEXMLElement) -> AEXMLElement? {
        if element.name == "linearGradient" || element.name == "radialGradient" { return element }
        for child in element.children {
            if let found = firstGradient(in: child) { return found }
        }
        return nil
    }

    /// a number or a percentage, as 0…1
    private static func svgNumber(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasSuffix("%") { return Double(text.dropLast()).map { $0 / 100 } }
        return Double(text)
    }

    /// `#rgb`, `#rrggbb`, `rgb(…)` or black/white; an ICC fallback after the colour is skipped
    private static func svgColor(_ text: String) -> RGBA? {
        guard let token = text.split(separator: " ").first.map(String.init)?.lowercased() else { return nil }
        switch token {
        case "black": return .black
        case "white": return RGBA(red: 1, green: 1, blue: 1)
        default: break
        }
        if token.hasPrefix("#") {
            var hex = String(token.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return nil }
            return RGBA(red: Double((rgb >> 16) & 0xff) / 255,
                        green: Double((rgb >> 8) & 0xff) / 255,
                        blue: Double(rgb & 0xff) / 255)
        }
        if token.hasPrefix("rgb("), token.hasSuffix(")") {
            let channels = token.dropFirst(4).dropLast().split(separator: ",").map { part -> Double? in
                let part = part.trimmingCharacters(in: .whitespaces)
                return part.hasSuffix("%") ? svgNumber(part) : Double(part).map { $0 / 255 }
            }
            guard channels.count == 3, let r = channels[0], let g = channels[1], let b = channels[2]
            else { return nil }
            return RGBA(red: r, green: g, blue: b)
        }
        return nil
    }

    private static func hex(_ color: RGBA) -> String {
        "#" + [color.red, color.green, color.blue]
            .map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }
            .joined()
    }
}

// MARK: embedded in a .kra

extension KritaGradient {
    /// profile Krita names for 8-bit sRGB
    private static let srgbProfile = "sRGB-elle-V2-srgbtrc.icc"

    /// the `<gradient type="stop">` Krita embeds in a gradient fill layer or gradient map's settings
    public init(embedded xml: String) throws(ReadError) {
        guard let doc = try? AEXMLDocument(xml: unwrapCDATA(xml)),
              doc.root.name == "gradient", doc.root.attributes["type"] == "stop"
        else { throw .notAGradient }
        var stops: [Stop] = []
        for stop in doc.root.children where stop.name == "stop" {
            guard var color = stop.children.first.flatMap(Self.koColor) else { throw .unsupportedColor }
            color.alpha = stop.attributes["alpha"].flatMap(Double.init) ?? 1
            let kind = stop.attributes["stoptype"].flatMap(Int.init).flatMap(Stop.Kind.init) ?? .color
            stops.append(Stop(offset: stop.attributes["offset"].flatMap(Double.init) ?? 0, color: color, kind: kind))
        }
        self = try Self.validated(name: doc.root.attributes["name"] ?? "", stops: stops)
    }

    /// the gradient as Krita embeds it, in 8-bit sRGB
    public var embedded: String {
        let root = AEXMLElement(name: "gradient", attributes: ["name": name, "type": "stop"])
        for stop in stops {
            let element = root.addChild(name: "stop", attributes: [
                "offset": String(stop.offset), "alpha": String(stop.color.alpha),
                "stoptype": String(stop.kind.rawValue), "bitdepth": "U8",
            ])
            element.addChild(name: "RGB", attributes: [
                "r": String(stop.color.red), "g": String(stop.color.green), "b": String(stop.color.blue),
                "space": Self.srgbProfile,
            ])
        }
        return root.xmlCompact
    }

    /// a KoColor `<RGB>` or `<Gray>` element as encoded sRGB; a linear `g10` profile is re-encoded
    private static func koColor(_ element: AEXMLElement) -> RGBA? {
        let linear = element.attributes["space"]?.contains("g10") == true
        func channel(_ key: String) -> Double? {
            guard let value = element.attributes[key].flatMap(Double.init) else { return nil }
            guard linear else { return value }
            return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        switch element.name {
        case "RGB":
            guard let r = channel("r"), let g = channel("g"), let b = channel("b") else { return nil }
            return RGBA(red: r, green: g, blue: b)
        case "Gray":
            guard let g = channel("g") else { return nil }
            return RGBA(red: g, green: g, blue: g)
        default:
            return nil
        }
    }
}
