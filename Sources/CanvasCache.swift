import Foundation

/// the last opened canvas, kept while its file is unchanged
@Observable @MainActor
final class CanvasCache {
    struct Entry {
        let url: URL
        let document: Document
        var modified: Date?
        var transform = ViewTransform()
    }

    private(set) var entry: Entry?

    /// the cached entry for `url` while its file is unchanged; anything else is dropped
    func entry(for url: URL) -> Entry? {
        guard let entry, entry.url == url, entry.modified != nil, entry.modified == Self.modified(url) else {
            entry = nil
            return nil
        }
        return entry
    }

    func store(_ document: Document, for url: URL) {
        entry = Entry(url: url, document: document, modified: Self.modified(url))
    }

    /// keeps the entry valid after the app's own write
    func saved(_ url: URL) {
        guard entry?.url == url else { return }
        entry?.modified = Self.modified(url)
    }

    func keep(_ transform: ViewTransform, for url: URL) {
        guard entry?.url == url else { return }
        entry?.transform = transform
    }

    func clear() {
        entry = nil
    }

    private static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
