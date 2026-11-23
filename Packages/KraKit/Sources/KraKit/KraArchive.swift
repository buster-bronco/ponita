import Foundation
import ZIPFoundation

/// A kra file (Zip archive with a mimetype and drawing editor entries)
public struct KraArchive {

    public enum OpenError: Error, Equatable {
        case notAZipFile
        case missingEntry(String)
        case wrongMimeType(String)
    }

    public static let mimeType = "application/x-krita"

    private let archive: Archive // ZIPFoundation stays private from the app

    public init(url: URL) throws {
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw OpenError.notAZipFile
        }

        let mime = String(decoding: try data(at: "mimetype"), as: UTF8.self)
        guard mime == Self.mimeType else {
            throw OpenError.wrongMimeType(mime)
        }
    }

    /// Decompressed bytes of an entry in archive
    public func data(at path: String) throws -> Data {
        guard let entry = archive[path] else {
            throw OpenError.missingEntry(path)
        }
        var result = Data()
        _ = try archive.extract(entry) { result.append($0) }
        return result
    }
}
