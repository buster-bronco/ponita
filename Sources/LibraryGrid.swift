import ImageIO
import KraKit
import SwiftUI

enum LibraryLayout: String {
    case grid, list
}

/// artwork and pixel size of library files, kept while each file is unchanged
@Observable @MainActor
final class LibraryThumbnails {
    struct Entry {
        let stamp: CanvasCache.Stamp?
        let image: CGImage?
        let size: CGSize?
    }

    private var entries: [URL: Entry] = [:]

    init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.entries = [:] }
        }
    }

    func entry(for url: URL) -> Entry? {
        guard let entry = entries[url], entry.stamp != nil, entry.stamp == CanvasCache.Stamp(url) else { return nil }
        return entry
    }

    func load(_ url: URL) async {
        guard entry(for: url) == nil else { return }
        let stamp = CanvasCache.Stamp(url)
        let (image, size) = await Task.detached { () -> (CGImage?, CGSize?) in
            guard let kra = try? KraArchive(url: url) else { return (nil, nil) }
            let size = (try? kra.document()).map { CGSize(width: $0.width, height: $0.height) }
            // blank files have neither until their first save
            let image = ["mergedimage.png", "preview.png"].lazy.compactMap { path -> CGImage? in
                guard let data = try? kra.data(at: path),
                      let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512,
                ] as CFDictionary)
            }.first
            return (image, size)
        }.value
        entries[url] = Entry(stamp: stamp, image: image, size: size)
    }
}

/// gallery of library files; `menu` holds each card's file actions
struct LibraryGrid<Menu: View>: View {
    let files: [URL]
    let thumbnails: LibraryThumbnails
    let open: (URL) -> Void
    @ViewBuilder let menu: (URL) -> Menu

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 24)], spacing: 24) {
                ForEach(files, id: \.self) { url in
                    Button { open(url) } label: {
                        LibraryCard(url: url, entry: thumbnails.entry(for: url))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(url) }
                    .task(id: url) { await thumbnails.load(url) }
                }
            }
            .padding(24)
        }
    }
}

private struct LibraryCard: View {
    let url: URL
    let entry: LibraryThumbnails.Entry?
    @Environment(\.displayScale) private var displayScale

    private var name: String { url.deletingPathExtension().lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) { artwork }
            Text(name)
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(entry?.size.map { "\(Int($0.width)) × \(Int($0.height))" } ?? " ")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var artwork: some View {
        if let image = entry?.image {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .background(Checkerboard())
                .overlay { Rectangle().strokeBorder(Chrome.line, lineWidth: 1 / displayScale) }
        } else {
            Rectangle()
                .fill(Chrome.fill)
                .aspectRatio(entry?.size ?? CGSize(width: 4, height: 3), contentMode: .fit)
                .overlay {
                    Image(systemName: "doc")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                }
                .overlay { Rectangle().strokeBorder(Chrome.line, lineWidth: 1 / displayScale) }
        }
    }
}
