import SwiftUI
import KraKit

/// Library list
/// nav between all cannvases
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var importError: String?
    @State private var ops = FileOps()
    @State private var cache = CanvasCache()

    var body: some View {
        NavigationStack {
            List(files, id: \.self) { url in
                NavigationLink(url.deletingPathExtension().lastPathComponent, value: url)
            }
            .overlay {
                if files.isEmpty {
                    ContentUnavailableView("No Files", systemImage: "doc",
                        description: Text("Import a .kra, or add one in Files under On My iPad › Ponita."))
                }
            }
            .navigationTitle("Ponita")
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
        .environment(ops)
        .environment(cache)
        .overlay { FileOpsModal(title: ops.busy) }
        .task { reload() }
        // Files app can change Documents/ while we're away.
        .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    }

    private func reload() {
        files = Library.files()
    }
}
