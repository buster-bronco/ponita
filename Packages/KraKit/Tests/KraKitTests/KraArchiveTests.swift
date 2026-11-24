import Foundation
import Testing
import ZIPFoundation
@testable import KraKit

@Test func opensMinimalKra() throws {
    let url = try makeKra(["mimetype": "application/x-krita", "maindoc.xml": "<DOC/>"])
    let kra = try KraArchive(url: url)
    #expect(try kra.data(at: "maindoc.xml") == Data("<DOC/>".utf8))
}

@Test func rejectsWrongMimeType() throws {
    let url = try makeKra(["mimetype": "image/png"])
    #expect(throws: KraArchive.OpenError.wrongMimeType("image/png")) {
        try KraArchive(url: url)
    }
}

@Test func reportsMissingEntry() throws {
    let url = try makeKra(["mimetype": "application/x-krita"])
    let kra = try KraArchive(url: url)
    #expect(throws: KraArchive.OpenError.missingEntry("maindoc.xml")) {
        try kra.data(at: "maindoc.xml")
    }
}

@Test func rejectsNonZip() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).kra")
    try Data("not a zip".utf8).write(to: url)
    #expect(throws: KraArchive.OpenError.notAZipFile) {
        try KraArchive(url: url)
    }
}

/// Writes a temp .kra from path → text pairs.
private func makeKra(_ files: [String: String]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).kra")
    let archive = try Archive(url: url, accessMode: .create)
    for (path, text) in files {
        let bytes = Data(text.utf8)
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count)) { position, size in
            bytes.subdata(in: Int(position) ..< Int(position) + size)
        }
    }
    return url
}

@Test func parsesLayerTree() throws {
    let xml = """
    <DOC><IMAGE><layers>
      <layer name="Top" nodetype="paintlayer" visible="1" opacity="255" channellockflags="1110" colorlabel="6" uuid="{79178136-ee4c-4bcd-a18e-b106ff3e8620}"/>
      <layer name="Group" nodetype="grouplayer" visible="0" opacity="128" uuid="{a2e0026a-925c-4a01-9a9d-6a49ea6ec447}">
        <layers>
          <layer name="Inner" nodetype="paintlayer" visible="1" opacity="255" selected="true" locked="1" channellockflags="1111" colorlabel="42" uuid="{cef69649-ce68-475f-93ac-0246176ba51d}"/>
        </layers>
      </layer>
    </layers></IMAGE></DOC>
    """

    let kra = try KraArchive(url: makeKra(["mimetype" : "application/x-krita", "maindoc.xml": xml]))
    let layers = try kra.layers()

    #expect(layers.map(\.name) == ["Top", "Group"])
    #expect(layers[0].id == UUID(uuidString: "79178136-ee4c-4bcd-a18e-b106ff3e8620"))
    #expect(layers[0].children == nil)
    #expect(layers[1].kind == .group)
    #expect(layers[1].visible == false)
    #expect(layers[1].opacity == 128)
    #expect(layers[0].opacityFraction == 1.0)
    #expect(layers[1].opacityFraction == 128.0 / Double(Layer.maxOpacity))
    #expect(layers[1].children?.map(\.name) == ["Inner"])
    #expect(layers[0].selected == false)
    #expect(layers.selectedID == UUID(uuidString: "cef69649-ce68-475f-93ac-0246176ba51d"))
    #expect(layers[0].alphaLocked == true)
    #expect(layers[0].locked == false)
    let inner = try #require(layers[1].children?.first)
    #expect(inner.alphaLocked == false)
    #expect(inner.locked == true)
    #expect(layers[0].colorLabel == .red)
    #expect(layers[1].colorLabel == Layer.ColorLabel.none)
    #expect(inner.colorLabel == Layer.ColorLabel.none)  // out of range
    #expect(layers.layer(id: inner.id)?.name == "Inner")
    // "Inner" sits in a hidden group, so only "Top" can be painted on.
    #expect(layers.paintableIDs == [layers[0].id])
}