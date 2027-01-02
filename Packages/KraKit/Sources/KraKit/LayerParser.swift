import AEXML
import Foundation

/// The image described by maindoc.xml.
public struct KraDocument: Sendable {
    /// Folder in the archive holding the layer data.
    public let name: String
    public let width: Int
    public let height: Int
    /// Krita colorspace id of the image, like `RGBA` or `GRAYAU16`
    public let colorSpace: String
    /// pixels per inch
    public let resolution: Int
    /// Top of stack first.
    public let layers: [Layer]
    /// nil for a file with no animation settings saved.
    public let animation: Animation?
    /// whether every vector shape can follow a moved canvas
    public internal(set) var canMove = true

    /// the document on a canvas `width` × `height` with its top-left at `x`, `y` of this one
    public func reframed(x: Int, y: Int, width: Int, height: Int) -> KraDocument {
        func moved(_ layers: [Layer]) -> [Layer] {
            layers.map { layer in
                var layer = layer
                // a clone's offset is from the layer it copies, and vector shapes hold their own
                if layer.kind != .clone, layer.kind != .shape {
                    layer.x -= x
                    layer.y -= y
                }
                layer.keyframes = layer.keyframes?.map { keyframe in
                    var keyframe = keyframe
                    keyframe.x -= x
                    keyframe.y -= y
                    return keyframe
                }
                layer.children = layer.children.map(moved)
                return layer
            }
        }
        return KraDocument(name: name, width: width, height: height, colorSpace: colorSpace, resolution: resolution,
                           layers: moved(layers), animation: animation, canMove: canMove)
    }
}

extension KraArchive {
    public func document() throws -> KraDocument {
        let doc = try AEXMLDocument(xml: try data(at: "maindoc.xml"))
        let image = doc.root["IMAGE"]
        let name = image.attributes["name"] ?? ""
        // Krita reads index.xml after maindoc, so it wins when both exist
        let index = (try? data(at: "\(name)/animation/index.xml")).flatMap { try? AEXMLDocument(xml: $0) }
        return KraDocument(
            name: name,
            width: image.attributes["width"].flatMap(Int.init) ?? 0,
            height: image.attributes["height"].flatMap(Int.init) ?? 0,
            colorSpace: image.attributes["colorspacename"] ?? "RGBA",
            resolution: image.attributes["x-res"].flatMap(Double.init).map { Int($0.rounded()) } ?? 300,
            layers: parseLayers(image["layers"], in: name),
            animation: index.flatMap { Animation($0.root) } ?? Animation(image["animation"]),
            canMove: try shapePaths.allSatisfy { VectorShapes.moved(try data(at: $0), x: 0, y: 0) != nil })
    }

    /// Layer tree from maindoc.xml, top of stack first.
    public func layers() throws -> [Layer] {
        try document().layers
    }

    /// Skips layers it can't read (unknown kind, bad attributes).
    /// `document` is the image name, the folder holding each layer's data.
    private func parseLayers(_ list: AEXMLElement, in document: String) -> [Layer] {
        list.children.compactMap { el in
            let parsedAttributes = el.attributes
            guard el.name == "layer",
                  let id = parsedAttributes["uuid"].flatMap({ UUID(uuidString: $0.trimmingCharacters(in: ["{", "}"])) }),
                  let kind = parsedAttributes["nodetype"].flatMap(Layer.Kind.init(rawValue:)),
                  let opacity = parsedAttributes["opacity"].flatMap(UInt8.init)
            else { return nil }

            let filename = parsedAttributes["filename"] ?? ""
            let generator = kind == .generator ? Layer.Generator(
                name: parsedAttributes["generatorname"] ?? "",
                version: parsedAttributes["generatorversion"].flatMap(Int.init) ?? 1,
                filterConfig: (try? data(at: "\(document)/layers/\(filename).filterconfig"))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "") : nil

            return Layer(
                id: id,
                name: parsedAttributes["name"] ?? "",
                visible: parsedAttributes["visible"] == "1",
                kind: kind,
                opacity: opacity,
                selected: parsedAttributes["selected"] == "true",
                locked: parsedAttributes["locked"] == "1",
                compositeOp: parsedAttributes["compositeop"] ?? "normal",
                // One flag per channel with alpha last; Inherit Alpha switches alpha off.
                inheritsAlpha: parsedAttributes["channelflags"].map { $0.count == 4 && $0.last == "0" } ?? false,
                // Same layout; Alpha Lock stops painting on the alpha channel.
                alphaLocked: kind == .paint
                    && (parsedAttributes["channellockflags"].map { $0.count == 4 && $0.last == "0" } ?? false),
                passThrough: parsedAttributes["passthrough"] == "1",
                colorLabel: parsedAttributes["colorlabel"].flatMap(Int.init)
                    .flatMap(Layer.ColorLabel.init(rawValue:)) ?? Layer.ColorLabel.none,
                filename: filename,
                x: parsedAttributes["x"].flatMap(Int.init) ?? 0,
                y: parsedAttributes["y"].flatMap(Int.init) ?? 0,
                colorSpace: parsedAttributes["colorspacename"],
                children: kind == .group ? parseLayers(el["layers"], in: document) : nil,
                generator: generator,
                keyframes: parsedAttributes["keyframes"].flatMap { file in
                    (try? data(at: "\(document)/layers/\(file)")).flatMap { try? [Layer.Keyframe](keyframesXML: $0) }
                }
            )
        }
    }
}
