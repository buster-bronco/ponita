import SwiftUI
import KraKit
import LibraryKit

/// Library list
/// nav between all cannvases
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var files: [URL] = []
    /// the canvas on screen; nil shows the library
    @State private var open: CanvasFile?
    @State private var importing = false
    @State private var creating = false
    @State private var settings = false
    @State private var renaming: URL?
    @State private var deleting: URL?
    @State private var toast: String?
    @State private var failure: (title: String, message: String)?
    @State private var ops = FileOps()
    @State private var cache = CanvasCache()
    @State private var thumbnails = LibraryThumbnails()
    @AppStorage("libraryLayout") private var layout = LibraryLayout.grid

    var body: some View {
        Group {
            if let open {
                CanvasView(file: open) { self.open = nil }
            } else {
                library
            }
        }
        .environment(ops)
        .environment(cache)
        .toast($toast, systemImage: "trash", font: .body)
        .panelHost()
        .overlay { FileOpsModal(title: ops.busy) }
        .task { reload() }
        .onChange(of: open) { if open == nil { reload() } }
        // Files app can change Documents/ while we're away.
        .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    }

    private var fileList: some View {
        List(files, id: \.self) { url in
            Button { open = CanvasFile(url) } label: {
                HStack {
                    Text(url.deletingPathExtension().lastPathComponent)
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
            .contextMenu { fileMenu(url) }
        }
    }

    /// the file actions for a list row or grid card
    @ViewBuilder
    private func fileMenu(_ url: URL) -> some View {
        Button("Rename…", systemImage: "pencil") { renaming = url }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            Task {
                await change("Duplicating…", failing: "Couldn’t duplicate") {
                    try Library.documents.copy(url)
                }
            }
        }
        ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = url }
    }

    private var library: some View {
        Group {
            switch layout {
            case .grid:
                LibraryGrid(files: files, thumbnails: thumbnails, open: { open = CanvasFile($0) }, menu: fileMenu)
            case .list:
                fileList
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
        .safeAreaInset(edge: .top, spacing: 0) {
            TopBar {
                Text("Ponita")
                    .font(.title2.bold())
                    .padding(.horizontal, 8)
                    .accessibilityAddTraits(.isHeader)
            } trailing: {
                Button(layout == .grid ? "List" : "Grid",
                       systemImage: layout == .grid ? "list.bullet" : "square.grid.2x2") {
                    layout = layout == .grid ? .list : .grid
                }
                Button("Import", systemImage: "square.and.arrow.down") { importing = true }
                Button("New Canvas", systemImage: "plus") { creating = true }
                    .keyboardShortcut("n")
                Button("Settings", systemImage: "gearshape") { settings = true }
                    .panel(isPresented: $settings) { SettingsPanel() }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.kra],
                      allowsMultipleSelection: true) { result in
            guard let urls = try? result.get() else { return }
            Task {
                await change("Importing…", failing: "Import failed") {
                    for url in urls { try Library.documents.copy(url) }
                }
            }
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
        .alert("Delete “\(deleting?.deletingPathExtension().lastPathComponent ?? "")”?",
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { url in
            Button("Delete", role: .destructive) {
                Task {
                    if await change("Deleting…", failing: "Couldn’t delete", { try Library.documents.trash(url) }) {
                        cache.removed(url)
                        toast = "Moved to Recently Deleted in the Files app"
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It moves to Recently Deleted in the Files app.")
        }
        .refreshable { reload() }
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
            open = CanvasFile(url)
        } catch {
            failure = ("Couldn’t create the canvas", error.localizedDescription)
        }
    }

    /// runs a file change behind the modal, then reloads; a failure shows under `title`
    @discardableResult
    private func change(_ busy: String, failing title: String,
                        _ op: @escaping @Sendable () throws -> Void) async -> Bool {
        defer { reload() }
        do {
            try await ops.run(busy) { try await Task.detached(operation: op).value }
            return true
        } catch {
            failure = (title, error.localizedDescription)
            return false
        }
    }

    private func reload() {
        files = Library.documents.files()
    }
}
