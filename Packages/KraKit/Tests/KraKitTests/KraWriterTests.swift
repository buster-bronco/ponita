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
