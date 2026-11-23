import Foundation

/// A Krita resource bundle (.bundle): a Zip of presets, brush tips and patterns.
public struct KritaBundle {
    public static let mimeType = "application/x-krita-resourcebundle"

    private let zip: MimeZip

    /// Throws `KraArchive.OpenError`, the same as opening a .kra.
    public init(url: URL) throws {
        zip = try MimeZip(url: url, mimeType: Self.mimeType)
    }

    /// Paint presets in the bundle (`paintoppresets/*.kpp`), sorted by path.
    public var presetPaths: [String] {
        zip.paths
            .filter { $0.hasPrefix("paintoppresets/") && $0.hasSuffix(".kpp") }
            .sorted()
    }

    public func preset(at path: String) throws -> KritaPreset {
        try KritaPreset(data: zip.data(at: path))
    }

    /// A resource file the presets refer to by name, e.g. `type: "brushes"`
    /// with a tip's filename, or `"patterns"` with a texture's. Nil if absent.
    public func resource(type: String, filename: String) -> Data? {
        try? zip.data(at: "\(type)/\(filename)")
    }
}
