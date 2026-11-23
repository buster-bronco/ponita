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
}
