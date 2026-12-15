import Foundation

/// a folder of .kra files; the folder itself is the source of truth
public struct Library: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == "kra" }
            .sorted {
                $0.deletingPathExtension().lastPathComponent
                    .localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending
            }
    }

    /// copies a file into the library as `name`, a file name without its extension, or as its own name; numbered on a name clash
    @discardableResult
    public func copy(_ source: URL, named name: String? = nil) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let dest = uniqueURL(for: name.map { $0 + ".kra" } ?? source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    /// `name` in the library, numbered when taken; names clash whatever their case
    public func uniqueURL(for name: String) -> URL {
        let taken = takenNames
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

    public enum NameProblem: Sendable {
        case empty
        /// a path separator, or a leading period that would hide the file
        case illegal
        case taken
    }

    /// what stops `name`, a file name without its extension, being used in the library
    /// the name `url` has now is free for it to keep, in any case
    public func problem(with name: String, replacing url: URL? = nil) -> NameProblem? {
        let name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return .empty }
        if name.hasPrefix(".") || name.contains("/") || name.contains(":") { return .illegal }
        let file = "\(name).kra".lowercased()
        return file != url?.lastPathComponent.lowercased() && takenNames.contains(file) ? .taken : nil
    }

    /// moves `url` to `name`, a file name without its extension; numbered when taken
    public func rename(_ url: URL, to name: String) throws -> URL {
        let file = name + ".kra"
        // its own name in another case isn't a clash
        let new = file.lowercased() == url.lastPathComponent.lowercased()
            ? folder.appending(path: file) : uniqueURL(for: file)
        try FileManager.default.moveItem(at: url, to: new)
        return new
    }

    /// moves `url` to Recently Deleted
    public func trash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// lowercased names of everything in the folder
    private var takenNames: Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
            .map { $0.lowercased() })
    }
}
