import SwiftUI
import LibraryKit

extension View {
    /// rename dialog for the file in `url`; `renamed` gets the old and new urls
    func renaming(_ url: Binding<URL?>, renamed: @escaping (URL, URL) -> Void) -> some View {
        modifier(Renaming(url: url, renamed: renamed))
    }
}

private struct Renaming: ViewModifier {
    @Binding var url: URL?
    let renamed: (URL, URL) -> Void

    @Environment(FileOps.self) private var ops
    @Environment(CanvasCache.self) private var cache
    @State private var name = ""
    @State private var failure: String?

    func body(content: Content) -> some View {
        let problem = Library.documents.problem(with: name, replacing: url)
        content
            .onChange(of: url) {
                if let url { name = url.deletingPathExtension().lastPathComponent }
            }
            .alert("Rename Canvas", isPresented: Binding(get: { url != nil }, set: { if !$0 { url = nil } }),
                   presenting: url) { url in
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Rename") { Task { await rename(url) } }
                    .disabled(problem != nil
                              || name.trimmingCharacters(in: .whitespaces) == url.deletingPathExtension().lastPathComponent)
            } message: { _ in
                if let problem { Text(problem.message(for: name)) }
            }
            .alert("Couldn’t Rename", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func rename(_ url: URL) async {
        let name = name.trimmingCharacters(in: .whitespaces)
        do {
            let new = try await ops.run("Renaming…") { try Library.documents.rename(url, to: name) }
            cache.moved(from: url, to: new)
            renamed(url, new)
        } catch {
            failure = error.localizedDescription
        }
    }
}
