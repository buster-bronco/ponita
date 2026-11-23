import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let kra = UTType(importedAs: "org.krita.kra")
}

/// The app's Documents/ folder. The folder itself is the source of truth.
enum Library {
    static var folder: URL { URL.documentsDirectory }

    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == "kra" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Copies a picked file into the library, renaming on name clash.
    @discardableResult
    static func importFile(_ source: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let dest = uniqueURL(for: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    private static func uniqueURL(for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var url = folder.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(base) \(n).\(ext)")
            n += 1
        }
        return url
    }
}
