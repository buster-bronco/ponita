import SwiftUI
import KraKit
import LibraryKit

/// Library list
/// nav between all cannvases
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var files: [URL] = []
    @State private var path: [CanvasFile] = []
    @State private var importing = false
    @State private var creating = false
    @State private var renaming: URL?
    @State private var failure: (title: String, message: String)?
    @State private var ops = FileOps()
    @State private var cache = CanvasCache()

    var body: some View {
        NavigationStack(path: $path) {
            List(files, id: \.self) { url in
                NavigationLink(url.deletingPathExtension().lastPathComponent, value: CanvasFile(url))
                    .contextMenu {
                        Button("Rename…", systemImage: "pencil") { renaming = url }
                    }
            }
            .overlay {
                if files.isEmpty {
                    ContentUnavailableView {
                        Label("No Files", systemImage: "doc")
                    } description: {
                        Text("Start a canvas, import a .kra, or add one in Files under On My iPad › Ponita.")
                    } actions: {
                        Button("New Canvas") { creating = true }
                    }
                }
            }
            .navigationTitle("Ponita")
            .navigationDestination(for: CanvasFile.self) { CanvasView(file: $0) }
            .toolbar {
                Button("Import", systemImage: "square.and.arrow.down") { importing = true }
                Button("New Canvas", systemImage: "plus") { creating = true }
                    .keyboardShortcut("n")
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.kra],
                          allowsMultipleSelection: true) { result in
                do {
                    for url in try result.get() { try Library.documents.importFile(url) }
                } catch {
                    failure = ("Import failed", error.localizedDescription)
                }
                reload()
            }
            .sheet(isPresented: $creating) {
                NewCanvasSheet { blank, name in
                    Task { await create(blank, named: name) }
                }
            }
            .alert(failure?.title ?? "", isPresented: .constant(failure != nil)) {
                Button("OK") { failure = nil }
            } message: {
                Text(failure?.message ?? "")
            }
            .renaming($renaming) { _, _ in reload() }
            .refreshable { reload() }
        }
        .environment(ops)
        .environment(cache)
        .overlay { FileOpsModal(title: ops.busy) }
        .task { reload() }
        .onChange(of: path) { if path.isEmpty { reload() } }
        // Files app can change Documents/ while we're away.
        .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    }

    /// writes the file, then opens it
    private func create(_ blank: KraBlank, named name: String) async {
        do {
            let url = try await ops.run("Creating…") {
                // numbered when the name was taken since the sheet checked it
                let url = Library.documents.uniqueURL(for: name + ".kra")
                try await Task.detached { try KraArchive.create(blank, named: name, at: url) }.value
                return url
            }
            reload()
            path = [CanvasFile(url)]
        } catch {
            failure = ("Couldn’t create the canvas", error.localizedDescription)
        }
    }

    private func reload() {
        files = Library.documents.files()
    }
}
