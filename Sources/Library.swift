import Foundation
import LibraryKit
import Observation
import UniformTypeIdentifiers

extension UTType {
    static let kra = UTType(importedAs: "org.krita.kra")
}

extension Library {
    /// the app's Documents/ folder
    static let documents = Library(folder: .documentsDirectory)
}

extension Library.NameProblem {
    func message(for name: String) -> String {
        switch self {
        case .empty: "Give the canvas a name."
        case .illegal: "A name can’t contain “/” or “:” or start with a period."
        case .taken: "A canvas named “\(name.trimmingCharacters(in: .whitespaces))” already exists."
        }
    }
}

/// a file in the library; stays the same file when its url changes
@Observable @MainActor
final class CanvasFile: Hashable {
    var url: URL
    var name: String { url.deletingPathExtension().lastPathComponent }

    init(_ url: URL) {
        self.url = url
    }

    nonisolated static func == (a: CanvasFile, b: CanvasFile) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
