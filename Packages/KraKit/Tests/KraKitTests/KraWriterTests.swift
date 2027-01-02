import AEXML
import CoreGraphics
import Foundation
import Testing
@testable import KraKit

private let examples = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "examples/kra")

private let depths = ["rgba-u8", "rgba-u16", "rgba-f16", "rgba-f32", "graya-u8", "graya-u16", "graya-f16", "graya-f32"]

private func fixture(_ name: String) -> URL {
    examples.appending(path: name + ".kra")
}

private func temporaryURL() -> URL {
    FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".kra")
}

private func bytes(_ image: CGImage) -> Data? {
    image.dataProvider?.data as Data?
}

private func images(in url: URL) throws -> [String: Data] {
    let kra = try KraArchive(url: url)
    let doc = try kra.document()
    var out: [String: Data] = [:]
    for layer in doc.layers.flattened where layer.kind == .paint {
        out[layer.name] = bytes(try kra.image(of: layer, in: doc))
    }
    return out
}

private func save(_ doc: KraDocument, pixels: [String: CGImage], from source: URL) throws -> URL {
    let url = temporaryURL()
    try KraArchive.save(KraSave(width: doc.width, height: doc.height, layers: doc.layers, animation: doc.animation,
                                pixels: pixels, merged: nil), to: url, from: source)
    return url
}

@Test(arguments: depths)
func rewrittenLayersKeepTheirPixelsAndDepth(_ depth: String) throws {
    let source = fixture("depth-" + depth)
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    #expect(doc.unwritableColorSpace == nil)
    let paint = doc.layers.flattened.filter { $0.kind == .paint }
    let pixels = try Dictionary(uniqueKeysWithValues: paint.map { ($0.filename, try kra.image(of: $0, in: doc)) })

    let url = try save(doc, pixels: pixels, from: source)
    defer { try? FileManager.default.removeItem(at: url) }

    let saved = try KraArchive(url: url).document()
    #expect(saved.colorSpace == doc.colorSpace)
    #expect(saved.layers.flattened.map(\.colorSpace) == doc.layers.flattened.map(\.colorSpace))
    #expect(try images(in: url) == images(in: source))
}

@Test func untouchedEntriesAreCopiedAndRemovedLayersDropped() throws {
    let source = examples.appending(path: "calas.kra")
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    let removed = try #require(doc.layers.flattened.last { $0.kind == .paint && $0.children == nil })
    let kept = try #require(doc.layers.flattened.first { $0.kind == .paint && $0.id != removed.id })
    var layers = doc.layers
    func drop(_ list: inout [Layer]) {
        list.removeAll { $0.id == removed.id }
        for i in list.indices where list[i].children != nil { drop(&list[i].children!) }
    }
    drop(&layers)

    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.save(KraSave(width: doc.width, height: doc.height, layers: layers, animation: doc.animation,
                                pixels: [:], merged: nil), to: url, from: source)

    let saved = try KraArchive(url: url)
    let dir = "\(doc.name)/"
    #expect(try saved.data(at: dir + "annotations/icc") == kra.data(at: dir + "annotations/icc"))
    #expect(try saved.data(at: dir + "layers/" + kept.filename) == kra.data(at: dir + "layers/" + kept.filename))
    #expect(throws: (any Error).self) { try saved.data(at: dir + "layers/" + removed.filename) }
}

@Test func movingTheSelectionKeepsEveryOtherEntry() throws {
    let source = examples.appending(path: "calas.kra")
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    let target = try #require(doc.layers.flattened.first { $0.id != doc.layers.selectedID })
    func mark(_ list: [Layer]) -> [Layer] {
        list.map { layer in
            var layer = layer
            layer.selected = layer.id == target.id
            layer.children = layer.children.map(mark)
            return layer
        }
    }

    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.save(KraSave(width: doc.width, height: doc.height, layers: mark(doc.layers),
                                animation: doc.animation, pixels: [:], merged: nil), to: url, from: source)

    let saved = try KraArchive(url: url)
    #expect(try saved.document().layers.selectedID == target.id)
    #expect(Set(saved.paths) == Set(kra.paths))
    for path in kra.paths where path != "maindoc.xml" {
        if path.hasSuffix(".xml") {
            #expect(try tree(AEXMLDocument(xml: saved.data(at: path)).root)
                    == tree(AEXMLDocument(xml: kra.data(at: path)).root), "\(path)")
        } else {
            #expect(try saved.data(at: path) == kra.data(at: path), "\(path)")
        }
    }
}

@Test func offsetsStayPutAcrossSaves() throws {
    let source = fixture("depth-rgba-u8")
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    let layer = try #require(doc.layers.first { $0.x != 0 || $0.y != 0 })
    let first = try save(doc, pixels: [layer.filename: try kra.image(of: layer, in: doc)], from: source)
    defer { try? FileManager.default.removeItem(at: first) }
    // the model still holds the offset it was loaded with
    let second = try save(doc, pixels: [:], from: first)
    defer { try? FileManager.default.removeItem(at: second) }

    #expect(try images(in: second) == images(in: source))
}

/// the layer's pixels in a window one tile wider than the canvas on every side
private func wideImage(of layer: Layer, in doc: KraDocument, kra: KraArchive) throws -> CGImage {
    let margin = TileFormat.side
    let wide = doc.reframed(x: -margin, y: -margin, width: doc.width + 2 * margin, height: doc.height + 2 * margin)
    return try kra.image(of: try #require(wide.layers.layer(id: layer.id)), in: wide)
}

/// every .kra in the examples folder
private let corpus = (try? FileManager.default.contentsOfDirectory(at: examples, includingPropertiesForKeys: nil))?
    .filter { $0.pathExtension == "kra" }.map(\.lastPathComponent).sorted() ?? []

/// an element's name, attributes, text and children in order, without indentation
private func tree(_ el: AEXMLElement) -> [String] {
    let attributes = el.attributes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    let text = el.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return ["<\(el.name)"] + attributes + [text] + el.children.flatMap(tree) + [">"]
}

// every paint entry rewritten from a surface nothing painted on
@Test(.serialized, arguments: corpus)
func savingWithoutEditsKeepsTheFile(_ file: String) throws {
    let source = examples.appending(path: file)
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    guard doc.unwritableColorSpace == nil else { return }
    var pixels: [String: CGImage] = [:]
    for layer in doc.layers.flattened where layer.kind == .paint {
        let entries: [(String, Layer.Keyframe?)] = layer.keyframes.map { $0.map { ($0.frame, $0) } }
            ?? [(layer.filename, nil)]
        for (entry, keyframe) in entries where pixels[entry] == nil {
            let image = try kra.image(of: layer, in: doc, keyframe: keyframe)
            pixels[entry] = try #require(SurfaceFormat(of: image).load(image)?.makeImage())
        }
    }

    let url = try save(doc, pixels: pixels, from: source)
    defer { try? FileManager.default.removeItem(at: url) }

    let saved = try KraArchive(url: url)
    #expect(Set(saved.paths) == Set(kra.paths))
    for path in kra.paths {
        if path.hasSuffix(".xml") {
            #expect(try tree(AEXMLDocument(xml: saved.data(at: path)).root)
                    == tree(AEXMLDocument(xml: kra.data(at: path)).root), "\(path)")
        } else {
            #expect(try saved.data(at: path) == kra.data(at: path), "\(path)")
        }
    }
}

@Test(arguments: depths)
func editsChangeOnlyTheirOwnPixels(_ depth: String) throws {
    let source = fixture("depth-" + depth)
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    let layer = try #require(doc.layers.first { $0.x != 0 || $0.y != 0 })
    let image = try kra.image(of: layer, in: doc)
    let surface = try #require(SurfaceFormat(of: image).load(image))
    let block = CGRect(x: doc.width / 4, y: doc.height / 4, width: doc.width / 2, height: doc.height / 2)
    surface.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    surface.fill(block)

    let url = try save(doc, pixels: [layer.filename: try #require(surface.makeImage())], from: source)
    defer { try? FileManager.default.removeItem(at: url) }

    let saved = try KraArchive(url: url)
    let savedDoc = try saved.document()
    let savedLayer = try #require(savedDoc.layers.first { $0.id == layer.id })
    let before = try #require(bytes(try wideImage(of: layer, in: doc, kra: kra)))
    let after = try #require(bytes(try wideImage(of: savedLayer, in: savedDoc, kra: saved)))

    let margin = TileFormat.side
    let width = doc.width + 2 * margin, height = doc.height + 2 * margin
    let pixel = before.count / (width * height)
    // the block's rows counted from the top
    let rows = margin + doc.height - Int(block.maxY) ..< margin + doc.height - Int(block.minY)
    let cols = margin + Int(block.minX) ..< margin + Int(block.maxX)
    var strayed = 0, painted = 0
    for y in 0..<height {
        for x in 0..<width {
            let at = (y * width + x) * pixel
            guard before[at ..< at + pixel] != after[at ..< at + pixel] else { continue }
            if rows.contains(y), cols.contains(x) { painted += 1 } else { strayed += 1 }
        }
    }
    #expect(painted > 0)
    #expect(strayed == 0)
}

@Test func newLayersTakeTheImageColorSpace() throws {
    let source = fixture("depth-rgba-u16")
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    let gradient = try #require(doc.layers.first { $0.x != 0 })
    let added = Layer(kind: .paint, name: "Added", filename: doc.layers.nextFilename)
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.save(KraSave(width: doc.width, height: doc.height, layers: [added] + doc.layers,
                                animation: doc.animation,
                                pixels: [added.filename: try kra.image(of: gradient, in: doc)], merged: nil),
                        to: url, from: source)

    let saved = try KraArchive(url: url)
    let savedDoc = try saved.document()
    let layer = try #require(savedDoc.layers.first { $0.id == added.id })
    #expect(layer.colorSpace == doc.colorSpace)
    #expect(bytes(try saved.image(of: layer, in: savedDoc)) == bytes(try kra.image(of: gradient, in: doc)))
}

@Test func otherColorModelsAreUnwritable() throws {
    let doc = KraDocument(name: "image", width: 1, height: 1, colorSpace: "CMYKA", resolution: 300, layers: [],
                          animation: nil)
    #expect(doc.unwritableColorSpace == "CMYKA")
}

private func blank(_ format: PixelFormat, background: CGColor?) -> KraBlank {
    KraBlank(width: 70, height: 50, format: format, resolution: 144, background: background)
}

@Test(arguments: depths)
func blankFilesReopenInEveryFormat(_ depth: String) throws {
    let id = try KraArchive(url: fixture("depth-" + depth)).document().colorSpace
    let format = try #require(PixelFormat(colorSpace: id))
    let settings = blank(format, background: CGColor(gray: 1, alpha: 1))
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.create(settings, named: "blank", at: url)

    let kra = try KraArchive(url: url)
    let doc = try kra.document()
    #expect(doc.colorSpace == id)
    #expect(doc.width == settings.width && doc.height == settings.height)
    #expect(doc.resolution == settings.resolution)
    let top = try #require(doc.layers.first), background = try #require(doc.layers.last)
    #expect(doc.layers.count == 2 && doc.layers.selectedID == top.id)
    #expect(try #require(bytes(try kra.image(of: top, in: doc))).allSatisfy { $0 == 0 })

    // every background pixel matches white drawn in the same format
    let filled = try kra.image(of: background, in: doc)
    let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    for corner in [CGPoint.zero, CGPoint(x: doc.width - 1, y: doc.height - 1)] {
        context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.draw(filled, in: CGRect(x: -corner.x, y: -corner.y, width: CGFloat(doc.width), height: CGFloat(doc.height)))
        let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect((0..<4).allSatisfy { pixel[$0] == .max })
    }
}

@Test func blankWithoutBackgroundHasOneClearLayer() throws {
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.create(blank(try #require(PixelFormat(colorSpace: "RGBA")), background: nil), named: "blank", at: url)

    let kra = try KraArchive(url: url)
    let doc = try kra.document()
    let layer = try #require(doc.layers.first)
    #expect(doc.layers.count == 1)
    #expect(try #require(bytes(try kra.image(of: layer, in: doc))).allSatisfy { $0 == 0 })
}

@Test func blankFileSavesLikeAnyOther() throws {
    let painted = try KraArchive(url: fixture("depth-rgba-u8"))
    let paintedDoc = try painted.document()
    let stroke = try painted.image(of: try #require(paintedDoc.layers.first), in: paintedDoc)
    let format = try #require(PixelFormat(colorSpace: paintedDoc.colorSpace))
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.create(KraBlank(width: paintedDoc.width, height: paintedDoc.height, format: format,
                                   resolution: paintedDoc.resolution, background: CGColor(gray: 1, alpha: 1)),
                          named: "blank", at: url)
    let before = try images(in: url)
    let doc = try KraArchive(url: url).document()
    let top = try #require(doc.layers.first)

    let saved = try save(doc, pixels: [top.filename: stroke], from: url)
    defer { try? FileManager.default.removeItem(at: saved) }
    let after = try images(in: saved)
    #expect(after[top.name] == bytes(stroke))
    #expect(after["Background"] == before["Background"])
}

@Test func blankNeedsPixels() throws {
    let format = try #require(PixelFormat(colorSpace: "RGBA"))
    #expect(throws: KraArchive.WriteError.emptyImage) {
        try KraArchive.create(KraBlank(width: 0, height: 10, format: format, resolution: 300, background: nil),
                              named: "blank", at: temporaryURL())
    }
}

/// pixels of every paint entry in `doc`, by entry name
private func entryImages(_ kra: KraArchive, in doc: KraDocument) throws -> [String: CGImage] {
    var out: [String: CGImage] = [:]
    for layer in doc.layers.flattened where layer.kind == .paint {
        for keyframe in layer.keyframes ?? [] {
            out[keyframe.frame] = try kra.image(of: layer, in: doc, keyframe: keyframe)
        }
        if layer.keyframes == nil { out[layer.filename] = try kra.image(of: layer, in: doc) }
    }
    return out
}

/// saves `source` cropped, then enlarged back, checking each canvas's pixels against the original
private func checkCropAndBack(_ source: URL) throws {
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    let x = doc.width / 5, y = doc.height / 3
    let cropped = doc.reframed(x: x, y: y, width: doc.width / 2, height: doc.height / 2)
    let expected = try entryImages(kra, in: cropped)

    let small = temporaryURL(), back = temporaryURL()
    defer { for url in [small, back] { try? FileManager.default.removeItem(at: url) } }
    // the layers as the app holds them, with the offsets they loaded with
    try KraArchive.save(KraSave(x: x, y: y, width: cropped.width, height: cropped.height, layers: doc.layers,
                                animation: doc.animation, pixels: expected, merged: nil), to: small, from: source)
    let smallKra = try KraArchive(url: small)
    let smallDoc = try smallKra.document()
    #expect(smallDoc.width == cropped.width && smallDoc.height == cropped.height)
    #expect(smallDoc.layers == cropped.layers)
    #expect(try entryImages(smallKra, in: smallDoc).mapValues(bytes) == expected.mapValues(bytes))
    for entry in expected.keys {
        let path = "\(doc.name)/layers/\(entry)"
        #expect(try smallKra.data(at: path) == kra.data(at: path), "\(path)")
    }

    try KraArchive.save(KraSave(x: -x, y: -y, width: doc.width, height: doc.height, layers: doc.layers,
                                animation: doc.animation, pixels: [:], merged: nil), to: back, from: small)
    let backKra = try KraArchive(url: back)
    let backDoc = try backKra.document()
    #expect(backDoc.layers == doc.layers)
    #expect(try entryImages(backKra, in: backDoc).mapValues(bytes) == entryImages(kra, in: doc).mapValues(bytes))
}

@Test(arguments: ["depth-rgba-u8", "depth-graya-f16", "bounce-group"])
func croppingKeepsWhatIsOffTheCanvas(_ file: String) throws {
    try checkCropAndBack(fixture(file))
}

@Test func croppingKeepsTheBackgroundColor() throws {
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.create(blank(try #require(PixelFormat(colorSpace: "RGBA")), background: CGColor(gray: 1, alpha: 1)),
                          named: "blank", at: url)
    try checkCropAndBack(url)
}

@Test func croppingMovesMasks() throws {
    let source = fixture("Horsedivers")
    let doc = try KraArchive(url: source).document()
    let url = temporaryURL()
    defer { try? FileManager.default.removeItem(at: url) }
    try KraArchive.save(KraSave(x: 10, y: 20, width: doc.width, height: doc.height, layers: doc.layers,
                                animation: doc.animation, pixels: [:], merged: nil), to: url, from: source)
    func masks(_ url: URL) throws -> [[Int?]] {
        try AEXMLDocument(xml: KraArchive(url: url).data(at: "maindoc.xml")).root
            .allDescendants { $0.name == "mask" }.map { el in ["x", "y"].map { el.attributes[$0].flatMap(Int.init) } }
    }
    let before = try masks(source)
    #expect(!before.isEmpty)
    #expect(try masks(url) == before.map { [$0[0].map { $0 - 10 }, $0[1].map { $0 - 20 }] })
}

// its offset is from the layer it copies, which moves with the canvas
@Test func reframingLeavesClonesOnTheirSource() {
    var clone = Layer(kind: .clone, name: "Clone", filename: "layer1")
    (clone.x, clone.y) = (4, 6)
    let doc = KraDocument(name: "image", width: 20, height: 20, colorSpace: "RGBA", resolution: 300, layers: [clone],
                          animation: nil)
    #expect(doc.reframed(x: 3, y: 5, width: 10, height: 10).layers == [clone])
}

// Krita reads shapes from their page, whatever the layer's own offset
@Test func croppingMovesVectorShapes() throws {
    let source = fixture("vector-shapes")
    let kra = try KraArchive(url: source)
    let doc = try kra.document()
    #expect(doc.canMove && !kra.shapePaths.isEmpty)
    let small = temporaryURL(), back = temporaryURL()
    defer { for url in [small, back] { try? FileManager.default.removeItem(at: url) } }
    func move(_ x: Int, _ y: Int, to url: URL, from source: URL) throws -> [[Double]] {
        try KraArchive.save(KraSave(x: x, y: y, width: doc.width, height: doc.height, layers: doc.layers,
                                    animation: doc.animation, pixels: [:], merged: nil), to: url, from: source)
        return try pages(url)
    }
    func pages(_ url: URL) throws -> [[Double]] {
        let kra = try KraArchive(url: url)
        return try kra.shapePaths.sorted().map { path in
            let svg = try AEXMLDocument(xml: kra.data(at: path)).root
            return (svg.attributes["viewBox"] ?? "").split(separator: " ").compactMap { Double($0) }
        }
    }
    let before = try pages(source)
    let points = 72 / Double(doc.resolution)
    #expect(try move(25, 50, to: small, from: source)
            == before.map { [$0[0] + 25 * points, $0[1] + 50 * points, $0[2], $0[3]] })
    #expect(try move(-25, -50, to: back, from: small) == before)
}
