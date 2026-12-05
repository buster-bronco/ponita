import AEXML
import CoreGraphics
import Foundation

extension Layer {
    /// A generator (fill) layer's settings: maindoc's `generatorname`/`generatorversion`
    /// and the params in `<filename>.filterconfig`. Krita regenerates the pixels from these.
    public struct Generator : Equatable, Sendable {
        /// Krita drops a layer whose generator name it doesn't know, so keep unknown names as-is.
        public var name: String
        public var version: Int
        /// Krita ignores each param's `type` on load, so values stay raw strings.
        public var params: [String: String]

        public init(name: String, version: Int, params: [String: String] = [:]) {
            self.name = name
            self.version = version
            self.params = params
        }

        /// A solid colour fill.
        public static func color(_ color: CGColor) -> Generator {
            var generator = Generator(name: "color", version: 1)
            generator.color = color
            return generator
        }

        /// Params from a `.filterconfig` document; empty if it doesn't parse.
        init(name: String, version: Int, filterConfig xml: String) {
            var params: [String: String] = [:]
            if let doc = try? AEXMLDocument(xml: unwrapCDATA(xml)) {
                for param in doc.root.children where param.name == "param" {
                    guard let key = param.attributes["name"] else { continue }
                    params[key] = param.value ?? ""
                }
            }
            self.init(name: name, version: version, params: params)
        }
    }
}

extension Layer.Generator {
    /// The `color` generator's colour, opaque since Krita keeps fill alpha in the layer opacity.
    /// Reads "Background as Fill Layer"'s `#rrggbb` and the Fill Layer dialog's KoColor XML;
    /// writes `#rrggbb`.
    public var color: CGColor? {
        get {
            guard let value = params["color"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            else { return nil }
            if value.hasPrefix("#") {
                let hex = value.dropFirst()
                guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return nil }
                return CGColor(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                               green: CGFloat((rgb >> 8) & 0xff) / 255,
                               blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
            }
            // <color><RGB r="…" g="…" b="…" space="…"/></color>, channels 0–1
            guard let doc = try? AEXMLDocument(xml: value) else { return nil }
            let rgb = doc.root["RGB"].attributes
            guard let r = rgb["r"].flatMap(Double.init),
                  let g = rgb["g"].flatMap(Double.init),
                  let b = rgb["b"].flatMap(Double.init)
            else { return nil }
            return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        set {
            guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
                  let components = newValue?.converted(to: srgb, intent: .defaultIntent, options: nil)?
                      .components, components.count >= 3
            else {
                params["color"] = nil
                return
            }
            let bytes = components.prefix(3).map { Int((min(max($0, 0), 1) * 255).rounded()) }
            params["color"] = "#" + bytes.map { String(format: "%02x", $0) }.joined()
        }
    }
}
