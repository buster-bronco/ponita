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
