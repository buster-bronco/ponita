import SwiftUI
import KraKit

/// Library list
/// nav between all cannvases
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List(files, id: \.self) { url in
                NavigationLink(url.deletingPathExtension().lastPathComponent, value: url)
            }
            .overlay {
                if files.isEmpty {
                    ContentUnavailableView("No Files", systemImage: "doc",
                        description: Text("Import a .kra, or add one in Files under On My iPad › Krablet."))
                }
            }
            .navigationTitle("Krablet")
            .navigationDestination(for: URL.self) { CanvasView(url: $0) }
            .toolbar {
                Button("Import", systemImage: "square.and.arrow.down") { importing = true }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.kra],
                          allowsMultipleSelection: true) { result in
                do {
                    for url in try result.get() { try Library.importFile(url) }
                } catch {
                    importError = error.localizedDescription
                }
                reload()
            }
            .alert("Import failed", isPresented: .constant(importError != nil)) {
                Button("OK") { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .refreshable { reload() }
        }
        .task { reload() }
        // Files app can change Documents/ while we're away.
        .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    }

    private func reload() {
        files = Library.files()
    }
}

struct CanvasView: View {
    let url: URL
    @State private var image: UIImage?
    @State private var message = "Loading…"

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Text(message)
            }
        }
        .navigationTitle(url.deletingPathExtension().lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: url) { load() }
    }

    private func load() {
        do {
            let kra = try KraArchive(url: url)
            image = UIImage(data: try kra.data(at: "mergedimage.png"))
        } catch {
            message = "Couldn't open: \(error)"
        }
    }
}
