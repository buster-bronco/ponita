import Foundation
import ZIPFoundation

/// A Zip archive whose `mimetype` entry names its format, the way Krita writes
/// both .kra documents and .bundle resource packs.
struct MimeZip {
    private let archive: Archive

    init(url: URL, mimeType: String) throws {
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw KraArchive.OpenError.notAZipFile
        }

        let mime = String(decoding: try data(at: "mimetype"), as: UTF8.self)
        guard mime == mimeType else {
            throw KraArchive.OpenError.wrongMimeType(mime)
        }
    }

    /// Decompressed bytes of an entry.
    func data(at path: String) throws -> Data {
        guard let entry = archive[path] else {
            throw KraArchive.OpenError.missingEntry(path)
        }
        var result = Data()
        _ = try archive.extract(entry) { result.append($0) }
        return result
    }

    /// Paths of every file entry, in archive order.
    var paths: [String] {
        archive.filter { $0.type == .file }.map(\.path)
    }

    /// copies `path` keeping its compression
    func copy(_ path: String, to writer: MimeZipWriter) throws {
        guard let entry = archive[path] else {
            throw KraArchive.OpenError.missingEntry(path)
        }
        try writer.add(path, try data(at: path), compressed: entry.isCompressed)
    }
}

/// zip writer with a leading stored `mimetype`
struct MimeZipWriter {
    private let archive: Archive

    init(url: URL, mimeType: String) throws {
        archive = try Archive(url: url, accessMode: .create)
        try add("mimetype", Data(mimeType.utf8), compressed: false)
    }

    func add(_ path: String, _ data: Data, compressed: Bool) throws {
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                             compressionMethod: compressed ? .deflate : .none) { position, size in
            data.subdata(in: Int(position) ..< Int(position) + size)
        }
    }
}
