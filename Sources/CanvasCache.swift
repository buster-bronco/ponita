import UIKit

/// the last opened canvas, kept while its file is unchanged
@Observable @MainActor
final class CanvasCache {
    struct Entry {
        var url: URL
        let document: Document
        var stamp: Stamp?
        var transform = ViewTransform()
    }

    /// what identifies one version of a file on disk
    struct Stamp: Equatable {
        let modified: Date?
        let size: Int?
        let id: NSObject?

        init?(_ url: URL) {
            guard let values = try? url.resourceValues(
                forKeys: [.contentModificationDateKey, .fileSizeKey, .fileResourceIdentifierKey]) else { return nil }
            modified = values.contentModificationDate
            size = values.fileSize
            id = values.fileResourceIdentifier as? NSObject
        }
    }

    private var entry: Entry?

    init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
    }

    /// the cached entry for `url` while its file is unchanged; anything else is dropped
    func entry(for url: URL) -> Entry? {
        guard let entry, entry.url == url, entry.stamp != nil, entry.stamp == Stamp(url) else {
            entry = nil
            return nil
        }
        return entry
    }

    func store(_ document: Document, for url: URL) {
        entry = Entry(url: url, document: document, stamp: Stamp(url))
    }

    /// keeps the entry valid after the app's own write
    func saved(_ url: URL) {
        guard entry?.url == url else { return }
        entry?.stamp = Stamp(url)
    }

    func keep(_ transform: ViewTransform, for url: URL) {
        guard entry?.url == url else { return }
        entry?.transform = transform
    }

    /// keeps the entry when the app moves its file
    func moved(from old: URL, to new: URL) {
        guard entry?.url == old else { return }
        entry?.url = new
    }

    /// drops the entry when the app deletes its file
    func removed(_ url: URL) {
        if entry?.url == url { entry = nil }
    }

    func clear() {
        entry = nil
    }
}
