import Foundation

/// A kra file (Zip archive with a mimetype and drawing editor entries)
public struct KraArchive {

    public enum OpenError: Error, Equatable {
        case notAZipFile
        case missingEntry(String)
        case wrongMimeType(String)
    }

    public static let mimeType = "application/x-krita"

    private let zip: MimeZip // ZIPFoundation stays private from the app

    public init(url: URL) throws {
        zip = try MimeZip(url: url, mimeType: Self.mimeType)
    }

    /// Decompressed bytes of an entry in archive
    public func data(at path: String) throws -> Data {
        try zip.data(at: path)
    }
}
