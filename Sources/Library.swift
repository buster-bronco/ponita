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

    /// `name` in the library, numbered when taken; names clash whatever their case
    static func uniqueURL(for name: String) -> URL {
        let taken = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
            .map { $0.lowercased() })
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var n = 2
        while taken.contains(candidate.lowercased()) {
            candidate = "\(base) \(n).\(ext)"
            n += 1
        }
        return folder.appending(path: candidate)
    }
}
