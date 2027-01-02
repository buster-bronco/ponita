import AEXML
import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// a save's layer tree, timeline and changed pixels
public struct KraSave: Sendable {
    /// the canvas's top-left in the source file's pixels
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int
    /// top of stack first
    public var layers: [Layer]
    public var animation: Animation?
    /// changed document-sized pixels by `filename` or keyframe `frame`
    public var pixels: [String: CGImage]
    /// flattened image for mergedimage.png and preview.png
    public var merged: CGImage?

    public init(x: Int = 0, y: Int = 0, width: Int, height: Int, layers: [Layer], animation: Animation?,
                pixels: [String: CGImage], merged: CGImage?) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.layers = layers
        self.animation = animation
        self.pixels = pixels
        self.merged = merged
    }
}

/// settings for a new image
public struct KraBlank: Sendable {
    public var width: Int
    public var height: Int
    public var format: PixelFormat
    /// pixels per inch
    public var resolution: Int
    /// Background layer colour; nil for a transparent canvas
    public var background: CGColor?

    public init(width: Int, height: Int, format: PixelFormat, resolution: Int, background: CGColor?) {
        self.width = width
        self.height = height
        self.format = format
        self.resolution = resolution
        self.background = background
    }
}

extension KraArchive {
    public enum WriteError: Error, Equatable {
        /// a colour model `PixelFormat` doesn't cover, like CMYK
        case unsupportedColorSpace(String)
        /// a new image with no pixels
        case emptyImage
        /// vector shapes in a form `canMove` rules out
        case unmovableShapes(String)
    }

    /// writes `save` to `url`, keeping everything else from the file at `source`
    public static func save(_ save: KraSave, to url: URL, from source: URL) throws {
        try KraWriter(origin: .file(KraArchive(url: source)), save: save).write(to: url)
    }

    /// new file with image `name`: an empty paint layer over an optional Background
    public static func create(_ blank: KraBlank, named name: String, at url: URL) throws {
        guard blank.width > 0, blank.height > 0 else { throw WriteError.emptyImage }
        var top = Layer(kind: .paint, name: [Layer]().nextName(for: .paint), filename: [Layer]().nextFilename)
        top.selected = true
        var layers = [top]
        var defaultPixels: [String: Data] = [:]
        if let color = blank.background {
            let background = Layer(kind: .paint, name: "Background", filename: layers.nextFilename)
            layers.append(background)
            let format = blank.format, space = format.defaultSpace
            let components = (color.converted(to: space, intent: .defaultIntent, options: nil)?.components ?? [])
                .map { Float($0) }
            let info: CGBitmapInfo = [.floatComponents, .byteOrder32Little,
                                      CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)]
            // one pixel through the tile encoder's conversion
            guard components.count == format.channels,
                  let provider = CGDataProvider(data: components.withUnsafeBufferPointer { Data(buffer: $0) } as CFData),
                  let pixel = CGImage(width: 1, height: 1, bitsPerComponent: 32, bitsPerPixel: 32 * components.count,
                                      bytesPerRow: 4 * components.count, space: space, bitmapInfo: info,
                                      provider: provider, decode: nil, shouldInterpolate: false,
                                      intent: .defaultIntent),
                  let cgFormat = format.imageFormat(in: space),
                  var buffer = try? vImage_Buffer(cgImage: pixel, format: cgFormat)
            else { throw PixelError.malformed("couldn't encode the background colour") }
            defer { buffer.free() }
            format.swapRedBlue(&buffer)
            defaultPixels[background.filename] = Data(bytes: buffer.data, count: format.pixelSize)
        }
        let save = KraSave(width: blank.width, height: blank.height, layers: layers, animation: nil,
                           pixels: [:], merged: nil)
        try KraWriter(origin: .blank(blank, name: name), save: save, defaultPixels: defaultPixels).write(to: url)
    }

    /// file entries in archive order
    var paths: [String] { zip.paths }

    func copy(_ path: String, to writer: MimeZipWriter) throws {
        try zip.copy(path, to: writer)
    }
}

private struct Output {
    var data: Data
    var compressed: Bool
}

private struct KraWriter {
    enum Origin {
        case file(KraArchive)
        /// new image named `name`
        case blank(KraBlank, name: String)
    }

    let origin: Origin
    let save: KraSave
    /// stored pixel filling an entry outside its tiles, by entry name
    var defaultPixels: [String: Data] = [:]

    var source: KraArchive? {
        if case .file(let archive) = origin { archive } else { nil }
    }

    /// Krita's 8-bit RGBA colorspace id
    static let rgba = "RGBA"
    static let allChannels = "1111"
    /// preview.png's longest side
    static let previewSize = 256
    static let kritaVersion = "5.2.3"

    static let kritaNamespace = "http://www.calligra.org/DTD/krita"
    static let keyframesNamespace = "http://www.calligra.org/DTD/krita-keyframes"
    static let documentInfoNamespace = "http://www.calligra.org/DTD/document-info"
    static let maindocDoctype = "DOC PUBLIC '-//KDE//DTD krita 2.0//EN' 'http://www.calligra.org/DTD/krita-2.0.dtd'"
    static let animationDoctype = "animation-metadata PUBLIC '-//KDE//DTD krita 1.1//EN' 'http://www.calligra.org/DTD/krita-1.1.dtd'"
    static let keyframesDoctype = "keyframes PUBLIC '-//KDE//DTD krita-keyframes 1.0//EN' 'http://www.calligra.org/DTD/krita-keyframes-1.0.dtd'"
    static let documentInfoDoctype = "document-info PUBLIC '-//KDE//DTD document-info 1.1//EN' 'http://www.calligra.org/DTD/document-info-1.1.dtd'"

    func write(to url: URL) throws {
        // the source as it sits on the saved canvas
        let sourceDoc = try source?.document()
            .reframed(x: save.x, y: save.y, width: save.width, height: save.height)
        let moved = save.x != 0 || save.y != 0
        let sourcePaths = Set(source?.paths ?? [])
        let sourceLayers = Dictionary(uniqueKeysWithValues: (sourceDoc?.layers.flattened ?? []).map { ($0.id, $0) })

        let maindoc: AEXMLDocument
        switch origin {
        case .file(let archive): maindoc = try AEXMLDocument(xml: archive.data(at: "maindoc.xml"))
        case .blank(let blank, let name): maindoc = Self.blankMaindoc(blank, name: name)
        }
        let image = maindoc.root["IMAGE"]
        let name = image.attributes["name"] ?? "image"
        let dir = "\(name)/layers/"
        image.attributes["width"] = String(save.width)
        image.attributes["height"] = String(save.height)
        let colorspace = image.attributes["colorspacename"] ?? Self.rgba
        guard let imageFormat = PixelFormat(colorSpace: colorspace) else {
            throw KraArchive.WriteError.unsupportedColorSpace(colorspace)
        }

        var outputs: [String: Output] = [:]
        var droppedOwners: Set<String> = []
        var droppedFiles: Set<String> = []

        let layers = save.layers.map { placed($0, source: sourceLayers, entries: sourcePaths, dir: dir) }
        let modelIDs = Set(layers.flattened.map(\.id))

        let layerList = image.children.first { $0.name == "layers" } ?? image.addChild(name: "layers")
        var original: [Layer.ID: AEXMLElement] = [:]
        for el in layerList.allDescendants(where: { $0.name == "layer" }) {
            guard let id = Self.uuid(of: el) else { continue }
            original[id] = el
            // removed layers drop their masks' files too
            if sourceLayers[id] != nil, !modelIDs.contains(id) {
                for named in [el] + el.allDescendants(where: { $0.attributes["filename"] != nil }) {
                    if let file = named.attributes["filename"] { droppedOwners.insert(file) }
                }
            }
        }

        func sourceHas(_ path: String) -> Bool {
            guard sourcePaths.contains(path), path.hasPrefix(dir) else { return sourcePaths.contains(path) }
            let file = String(path.dropFirst(dir.count))
            return !droppedFiles.contains(path) && !droppedOwners.contains { file == $0 || file.hasPrefix($0 + ".") }
        }

        if moved {
            // masks, unread layers, and keyframes of anything but paint
            for el in layerList.allDescendants(where: { $0.attributes["nodetype"] != nil }) {
                let layer = Self.uuid(of: el).flatMap { sourceLayers[$0] }
                if layer == nil { shift(el) }
                guard layer?.kind != .paint, let file = el.attributes["keyframes"], sourceHas(dir + file),
                      let data = try source?.data(at: dir + file) else { continue }
                let keyframes = try AEXMLDocument(xml: data)
                for offset in keyframes.root.allDescendants(where: { $0.name == "offset" }) { shift(offset) }
                outputs[dir + file] = Output(data: Self.xml(keyframes.root, doctype: Self.keyframesDoctype),
                                             compressed: true)
            }
            // points per pixel
            let scale = ["x-res", "y-res"].map { 72 / (image.attributes[$0].flatMap(Double.init) ?? 300) }
            for path in source?.shapePaths ?? [] where sourceHas(path) {
                guard let data = try source?.data(at: path),
                      let shapes = VectorShapes.moved(data, x: Double(save.x) * scale[0], y: Double(save.y) * scale[1])
                else { throw KraArchive.WriteError.unmovableShapes(path) }
                outputs[path] = Output(data: shapes, compressed: true)
            }
        }

        /// a layer's stored format; new layers take the image's
        func format(of layer: Layer) throws -> PixelFormat {
            let id = original[layer.id]?.attributes["colorspacename"] ?? colorspace
            guard let format = PixelFormat(colorSpace: id) else { throw KraArchive.WriteError.unsupportedColorSpace(id) }
            return format
        }
        for layer in layers.flattened where layer.kind == .paint {
            let entries = [layer.filename] + (layer.keyframes?.map(\.frame) ?? [])
            if entries.contains(where: { save.pixels[$0] != nil }) { _ = try format(of: layer) }
        }

        rebuild(layerList, with: layers, original: original, sourceIDs: Set(sourceLayers.keys), colorSpace: colorspace)

        // profile for layers without one
        let fallbackICC = (try? source?.data(at: "\(name)/annotations/icc"))
            ?? (source == nil ? imageFormat.defaultSpace : CGColorSpace(name: CGColorSpace.sRGB))?.copyICCData() as Data?
        let fallbackSpace = fallbackICC.flatMap { CGColorSpace(iccData: $0 as CFData) }

        for layer in layers.flattened {
            let previous = sourceLayers[layer.id]
            switch layer.kind {
            case .paint:
                let entries = [layer.filename] + (layer.keyframes?.map(\.frame) ?? [])
                // orphaned frames
                let frames = Set(entries)
                for path in sourcePaths where path.hasPrefix(dir + layer.filename + ".f") {
                    let base = Self.entryBase(String(path.dropFirst(dir.count)))
                    let rest = base.dropFirst(layer.filename.count + 2)
                    if Int(rest) != nil, !frames.contains(base) { droppedFiles.insert(path) }
                }
                if !layer.isAnimated, previous?.isAnimated == true {
                    droppedFiles.insert(dir + layer.filename + ".keyframes.xml")
                }

                let changed = entries.contains { save.pixels[$0] != nil }
                let missing = entries.contains { !sourceHas(dir + $0) }
                if changed || missing {
                    let format = try format(of: layer)
                    let iccPath = dir + layer.filename + ".icc"
                    var space = format.defaultSpace
                    if sourceHas(iccPath), let data = try? source?.data(at: iccPath),
                       let own = CGColorSpace(iccData: data as CFData), format.fits(own) {
                        space = own
                    } else if let fallbackICC, let fallbackSpace, format.fits(fallbackSpace) {
                        space = fallbackSpace
                        if previous == nil { outputs[iccPath] = Output(data: fallbackICC, compressed: true) }
                    }
                    for entry in Set(entries) {
                        let path = dir + entry
                        let tiles: Data?
                        var baseline: Baseline?
                        if let pixels = save.pixels[entry] {
                            let keyframe = previous?.keyframes?.first { $0.frame == entry }
                            if let source, let sourceDoc, let previous, sourcePaths.contains(path),
                               keyframe != nil || entry == previous.filename {
                                let fill = (try? source.data(at: path + ".defaultpixel")).map { [UInt8]($0) }
                                baseline = Baseline(
                                    tiles: try TiledData(try source.data(at: path), pixelSize: format.pixelSize),
                                    x: keyframe?.x ?? previous.x, y: keyframe?.y ?? previous.y,
                                    defaultPixel: fill.flatMap { $0.count == format.pixelSize ? $0 : nil }
                                        ?? [UInt8](repeating: 0, count: format.pixelSize),
                                    stored: try source.image(of: previous, in: sourceDoc, keyframe: keyframe),
                                    like: pixels)
                                guard baseline != nil else {
                                    throw KraArchive.PixelError.malformed("couldn't compare \(entry) with its stored pixels")
                                }
                            }
                            tiles = tiledData(of: pixels, in: space, format: format, baseline: baseline)
                        } else if !sourceHas(path) {
                            tiles = TileFormat.header(tiles: 0, pixelSize: format.pixelSize)
                        } else {
                            continue
                        }
                        guard let tiles else { throw KraArchive.PixelError.malformed("couldn't encode \(entry)") }
                        outputs[path] = Output(data: tiles, compressed: false)
                        if baseline == nil {
                            outputs[path + ".defaultpixel"] = Output(data: defaultPixels[entry] ?? Data(count: format.pixelSize),
                                                                     compressed: true)
                        }
                    }
                }

                if layer.isAnimated, let keyframes = layer.keyframes {
                    let path = dir + (original[layer.id]?.attributes["keyframes"] ?? layer.filename + ".keyframes.xml")
                    if moved || previous?.keyframes != keyframes || !sourceHas(path) {
                        outputs[path] = Output(data: keyframesXML(keyframes, base: sourceHas(path) ? path : nil),
                                               compressed: true)
                    }
                }

            case .generator:
                guard let generator = layer.generator else { break }
                let config = dir + layer.filename + ".filterconfig"
                if previous?.generator?.params != generator.params || !sourceHas(config) {
                    outputs[config] = Output(data: Self.filterConfig(generator), compressed: true)
                }
                let selection = dir + layer.filename + ".pixelselection"
                if !sourceHas(selection) {
                    // default fill layer mask
                    outputs[selection] = Output(data: TileFormat.header(tiles: 0, pixelSize: 1), compressed: true)
                    outputs[selection + ".defaultpixel"] = Output(data: Data([0xff]), compressed: true)
                }

            default:
                break
            }
        }

        if let animation = save.animation {
            let animationElement = image.children.first { $0.name == "animation" } ?? image.addChild(name: "animation")
            Self.set(animation, on: animationElement)
            let indexPath = "\(name)/animation/index.xml"
            let index = (try? source?.data(at: indexPath)).flatMap { try? AEXMLDocument(xml: $0) }
                ?? AEXMLDocument(root: AEXMLElement(name: "animation-metadata",
                                                    attributes: ["xmlns": Self.kritaNamespace]))
            Self.set(animation, on: index.root)
            outputs[indexPath] = Output(data: Self.xml(index.root, doctype: Self.animationDoctype), compressed: true)
        }

        if source == nil, let fallbackICC {
            outputs["\(name)/annotations/icc"] = Output(data: fallbackICC, compressed: true)
        }

        // hidden temp file, swapped in when done
        let temp = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).saving")
        try? FileManager.default.removeItem(at: temp)
        do {
            let writer = try MimeZipWriter(url: temp, mimeType: KraArchive.mimeType)
            try writer.add("maindoc.xml", Self.xml(maindoc.root, doctype: Self.maindocDoctype), compressed: true)
            if let source, sourcePaths.contains("documentinfo.xml") {
                try source.copy("documentinfo.xml", to: writer)
            } else {
                try writer.add("documentinfo.xml", Self.documentInfo(title: name), compressed: true)
            }
            let merged = save.merged.flatMap { Self.png($0) }
            let preview = merged.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [
                    kCGImageSourceThumbnailMaxPixelSize: Self.previewSize,
                    kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary) }
                .flatMap { Self.png($0) }
            if let preview { try writer.add("preview.png", preview, compressed: false) }

            let written: Set<String> = ["mimetype", "maindoc.xml", "documentinfo.xml"]
            for path in source?.paths ?? [] where !written.contains(path) && outputs[path] == nil && sourceHas(path) {
                if path == "preview.png", preview != nil { continue }
                if path == "mergedimage.png", merged != nil { continue }
                try source?.copy(path, to: writer)
            }
            for path in outputs.keys.sorted() {
                try writer.add(path, outputs[path]!.data, compressed: outputs[path]!.compressed)
            }
            if let merged { try writer.add("mergedimage.png", merged, compressed: false) }

            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    // MARK: layer tree

    /// moves an element's offset onto the saved canvas
    private func shift(_ el: AEXMLElement) {
        for (key, by) in [("x", save.x), ("y", save.y)] {
            if let value = el.attributes[key].flatMap(Int.init) { el.attributes[key] = String(value - by) }
        }
    }

    /// offsets as stored: an entry the source holds keeps its offset, a new one sits at the origin
    private func placed(_ layer: Layer, source: [Layer.ID: Layer], entries: Set<String>, dir: String) -> Layer {
        var layer = layer
        let previous = source[layer.id]
        if layer.kind != .paint, let previous { (layer.x, layer.y) = (previous.x, previous.y) }
        if layer.kind == .paint {
            func offset(of entry: String, stored: (x: Int, y: Int)?) -> (x: Int, y: Int) {
                save.pixels[entry] == nil || entries.contains(dir + entry) ? stored ?? (0, 0) : (0, 0)
            }
            let own = previous.map { (x: $0.x, y: $0.y) }
            (layer.x, layer.y) = offset(of: layer.filename, stored: own)
            layer.keyframes = layer.keyframes?.map { keyframe in
                var keyframe = keyframe
                // a layer animated since the last save keeps its entry as the first keyframe
                let stored = previous?.keyframes?.first { $0.frame == keyframe.frame }.map { (x: $0.x, y: $0.y) }
                    ?? (keyframe.frame == previous?.filename ? own : nil)
                (keyframe.x, keyframe.y) = offset(of: keyframe.frame, stored: stored)
                return keyframe
            }
        }
        layer.children = layer.children?.map { placed($0, source: source, entries: entries, dir: dir) }
        return layer
    }

    /// reorders `list` to `layers` reusing original elements
    /// an unparsed one, like a mask, stays after the layer it followed
    private func rebuild(_ list: AEXMLElement, with layers: [Layer], original: [Layer.ID: AEXMLElement],
                         sourceIDs: Set<Layer.ID>, colorSpace: String) {
        let staying = Set(layers.map(\.id))
        // unparsed elements by the layer before them; nil for those leading the list
        var unread: [Layer.ID?: [AEXMLElement]] = [:]
        var before: Layer.ID?
        for el in list.children {
            if el.name == "layer", let id = Self.uuid(of: el), sourceIDs.contains(id) {
                if staying.contains(id) { before = id }
            } else {
                unread[before, default: []].append(el)
            }
        }
        for child in list.children { child.removeFromParent() }
        for el in unread[nil] ?? [] { list.addChild(el) }
        for layer in layers {
            let el = original[layer.id] ?? AEXMLElement(name: "layer", attributes: Self.newAttributes(layer, colorSpace: colorSpace))
            el.removeFromParent()
            Self.apply(layer, to: el)
            list.addChild(el)
            if layer.kind == .group {
                let children = el.children.first { $0.name == "layers" } ?? el.addChild(name: "layers")
                rebuild(children, with: layer.children ?? [], original: original, sourceIDs: sourceIDs,
                        colorSpace: colorSpace)
            }
            for el in unread[layer.id] ?? [] { list.addChild(el) }
        }
    }

    private static func uuid(of el: AEXMLElement) -> Layer.ID? {
        el.attributes["uuid"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: ["{", "}"])) }
    }

    /// Krita defaults for a new layer
    private static func newAttributes(_ layer: Layer, colorSpace: String) -> [String: String] {
        var attributes = ["collapsed": "0", "colorspacename": colorSpace, "channelflags": "",
                          "intimeline": layer.kind == .paint ? "1" : "0"]
        if layer.kind == .paint {
            attributes["onionskin"] = "0"
            attributes["channellockflags"] = allChannels
        }
        return attributes
    }

    /// sets the attributes `parseLayers` reads
    private static func apply(_ layer: Layer, to el: AEXMLElement) {
        var a = el.attributes
        a["uuid"] = "{\(layer.id.uuidString.lowercased())}"
        a["name"] = layer.name
        a["nodetype"] = layer.kind.rawValue
        a["filename"] = layer.filename
        a["visible"] = layer.visible ? "1" : "0"
        a["opacity"] = String(layer.opacity)
        a["locked"] = layer.locked ? "1" : "0"
        a["compositeop"] = layer.compositeOp
        a["colorlabel"] = String(layer.colorLabel.rawValue)
        a["x"] = String(layer.x)
        a["y"] = String(layer.y)
        a["selected"] = layer.selected ? "true" : nil
        a["channelflags"] = alphaFlag(a["channelflags"], off: layer.inheritsAlpha, unset: "")
        if layer.kind == .paint {
            a["channellockflags"] = alphaFlag(a["channellockflags"], off: layer.alphaLocked, unset: allChannels)
        }
        if layer.kind == .group {
            a["passthrough"] = layer.passThrough ? "1" : "0"
        }
        if let generator = layer.generator {
            a["generatorname"] = generator.name
            a["generatorversion"] = String(generator.version)
        }
        if layer.isAnimated {
            a["keyframes"] = a["keyframes"] ?? layer.filename + ".keyframes.xml"
        } else if layer.kind == .paint {
            a["keyframes"] = nil
        }
        el.attributes = a
    }

    /// channel flags with alpha last
    private static func alphaFlag(_ current: String?, off: Bool, unset: String) -> String {
        let four = current.map { $0.count == 4 } ?? false
        let isOff = four && current?.last == "0"
        if isOff == off { return current ?? unset }
        let rgb = String((four ? current! : allChannels).prefix(3))
        return off ? rgb + "0" : (four ? rgb + "1" : unset)
    }

    // MARK: entries

    /// entry name without sidecar suffixes
    private static func entryBase(_ file: String) -> String {
        for suffix in [".defaultpixel", ".icc", ".keyframes.xml", ".filterconfig", ".pixelselection"]
        where file.hasSuffix(suffix) {
            return entryBase(String(file.dropLast(suffix.count)))
        }
        return file
    }

    /// keyframes.xml with `keyframes` as its content channel
    private func keyframesXML(_ keyframes: [Layer.Keyframe], base path: String?) -> Data {
        let doc = path.flatMap { try? source?.data(at: $0) }.flatMap { try? AEXMLDocument(xml: $0) }
            ?? AEXMLDocument(root: AEXMLElement(name: "keyframes",
                                                attributes: ["xmlns": Self.keyframesNamespace]))
        let channel = doc.root.children.first {
            $0.name.lowercased() == "channel" && $0.attributes["name"] == "content"
        } ?? doc.root.addChild(name: "channel", attributes: ["name": "content"])
        for child in channel.children { child.removeFromParent() }
        for keyframe in keyframes {
            let el = channel.addChild(name: "keyframe", attributes: [
                "time": String(keyframe.time), "color-label": String(keyframe.colorLabel.rawValue),
                "frame": keyframe.frame])
            el.addChild(name: "offset", attributes: ["type": "point", "x": String(keyframe.x), "y": String(keyframe.y)])
        }
        return Self.xml(doc.root, doctype: Self.keyframesDoctype)
    }

    private static func filterConfig(_ generator: Layer.Generator) -> Data {
        var xml = "<!DOCTYPE params>\n<params version=\"\(generator.version)\">\n"
        for (name, value) in generator.params.sorted(by: { $0.key < $1.key }) {
            let cdata = value.replacingOccurrences(of: "]]>", with: "]]]]><![CDATA[>")
            xml += " <param name=\"\(name)\" type=\"string\"><![CDATA[\(cdata)]]></param>\n"
        }
        xml += "</params>\n"
        return Data(xml.utf8)
    }

    private static func set(_ animation: Animation, on el: AEXMLElement) {
        func child(_ name: String) -> AEXMLElement {
            el.children.first { $0.name == name } ?? el.addChild(name: name)
        }
        child("framerate").attributes = ["value": String(animation.framerate), "type": "value"]
        child("range").attributes = ["from": String(animation.range.lowerBound),
                                     "to": String(animation.range.upperBound), "type": "timerange"]
        child("currentTime").attributes = ["value": String(animation.currentTime), "type": "value"]
    }

    private static func xml(_ root: AEXMLElement, doctype: String) -> Data {
        Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE \(doctype)>\n\(root.xml)\n".utf8)
    }

    private static func blankMaindoc(_ blank: KraBlank, name: String) -> AEXMLDocument {
        let root = AEXMLElement(name: "DOC", attributes: [
            "xmlns": kritaNamespace, "syntaxVersion": "2.0",
            "editor": "Krita", "kritaVersion": kritaVersion])
        let image = root.addChild(name: "IMAGE", attributes: [
            "name": name, "mime": "application/x-kra", "description": "", "colorspacename": blank.format.id,
            "profile": blank.format.defaultProfileName,
            "x-res": String(blank.resolution), "y-res": String(blank.resolution)])
        image.addChild(name: "layers")
        return AEXMLDocument(root: root)
    }

    private static func documentInfo(title: String) -> Data {
        let now = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                              formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime,
                                                              .withDashSeparatorInDate])
        let root = AEXMLElement(name: "document-info", attributes: ["xmlns": documentInfoNamespace])
        let about = root.addChild(name: "about")
        about.addChild(name: "title", value: title)
        about.addChild(name: "creation-date", value: now)
        about.addChild(name: "date", value: now)
        return xml(root, doctype: documentInfoDoctype)
    }

    // MARK: images

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
