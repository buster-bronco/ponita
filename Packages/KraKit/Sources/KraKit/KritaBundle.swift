import AEXML
import Foundation

/// A Krita resource bundle (.bundle): a Zip of presets, brush tips and patterns.
public struct KritaBundle {
    public static let mimeType = "application/x-krita-resourcebundle"

    private let zip: MimeZip
    /// Tags per file path, from META-INF/manifest.xml (e.g. "★ My Favorites").
    private let tagsByPath: [String: [String]]

    /// Krita's default tag for favourite presets, as written in bundle manifests.
    public static let favoritesTag = "★ My Favorites"

    /// Throws `KraArchive.OpenError`, the same as opening a .kra.
    public init(url: URL) throws {
        zip = try MimeZip(url: url, mimeType: Self.mimeType)
        tagsByPath = (try? zip.data(at: "META-INF/manifest.xml")).map(Self.parseTags) ?? [:]
    }

    /// Paint presets in the bundle (`paintoppresets/*.kpp`), sorted by path.
    public var presetPaths: [String] {
        zip.paths
            .filter { $0.hasPrefix("paintoppresets/") && $0.hasSuffix(".kpp") }
            .sorted()
    }

    /// Tags the bundle's manifest gives the file at `path`; empty if none.
    public func tags(at path: String) -> [String] {
        tagsByPath[path] ?? []
    }

    public func preset(at path: String) throws -> KritaPreset {
        try KritaPreset(data: zip.data(at: path))
    }

    /// A resource file the presets refer to by name, e.g. `type: "brushes"`
    /// with a tip's filename, or `"patterns"` with a texture's. Nil if absent.
    public func resource(type: String, filename: String) -> Data? {
        try? zip.data(at: "\(type)/\(filename)")
    }

    private static func parseTags(_ manifest: Data) -> [String: [String]] {
        guard let doc = try? AEXMLDocument(xml: manifest) else { return [:] }
        var result: [String: [String]] = [:]
        for entry in doc.root["manifest:file-entry"].all ?? [] {
            guard let path = entry.attributes["manifest:full-path"] else { continue }
            let tags = entry["manifest:tags"]["manifest:tag"].all?.compactMap(\.value) ?? []
            if !tags.isEmpty { result[path] = tags }
        }
        return result
    }
}
