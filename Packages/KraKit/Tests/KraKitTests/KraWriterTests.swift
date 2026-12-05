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
    let doc = KraDocument(name: "image", width: 1, height: 1, colorSpace: "CMYKA", layers: [], animation: nil)
    #expect(doc.unwritableColorSpace == "CMYKA")
}
