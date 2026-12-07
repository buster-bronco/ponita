import Foundation
import Testing
import LibraryKit

/// runs `body` on a library in a new temporary folder, removed afterwards
private func withLibrary(_ body: (Library) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(Library(folder: folder))
}

@discardableResult
private func makeFile(_ name: String, in folder: URL) throws -> URL {
    let url = folder.appending(path: name)
    try Data(name.utf8).write(to: url)
    return url
}

private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
}

private func names(in library: Library) -> Set<String> {
    Set(library.files().map(\.lastPathComponent))
}

@Test func filesListsVisibleKraFiles() throws {
    try withLibrary { library in
        try makeFile("a.kra", in: library.folder)
        try makeFile("B.KRA", in: library.folder)
        try makeFile("notes.txt", in: library.folder)
        try makeFile(".hidden.kra", in: library.folder)
        #expect(names(in: library) == ["a.kra", "B.KRA"])
    }
}

@Test func uniqueURLAvoidsNamesTakenInAnyCase() throws {
    try withLibrary { library in
        #expect(library.uniqueURL(for: "Sketch.kra").lastPathComponent == "Sketch.kra")

        try makeFile("sketch.kra", in: library.folder)
        let unique = library.uniqueURL(for: "Sketch.kra")
        #expect(unique.lastPathComponent.lowercased() != "sketch.kra")
        #expect(unique.pathExtension == "kra")
        #expect(!exists(unique))
    }
}

@Test func problemReportsUnusableNames() throws {
    try withLibrary { library in
        let horse = try makeFile("Horse.kra", in: library.folder)
        #expect(library.problem(with: "") == .empty)
        #expect(library.problem(with: "   ") == .empty)
        #expect(library.problem(with: ".horse") == .illegal)
        #expect(library.problem(with: "a/b") == .illegal)
        #expect(library.problem(with: "a:b") == .illegal)
        #expect(library.problem(with: "horse") == .taken)
        #expect(library.problem(with: "Pony") == nil)
        // a file keeps its own name, in another case too
        #expect(library.problem(with: "HORSE", replacing: horse) == nil)
    }
}

@Test func renameMovesTheFile() throws {
    try withLibrary { library in
        let old = try makeFile("old.kra", in: library.folder)
        let new = try library.rename(old, to: "new")
        #expect(names(in: library) == ["new.kra"])
        #expect(new.lastPathComponent == "new.kra")

        // a taken name keeps both files
        let other = try makeFile("other.kra", in: library.folder)
        let moved = try library.rename(new, to: "Other")
        #expect(exists(other) && exists(moved))
        #expect(names(in: library).count == 2)
        #expect(names(in: library).contains("other.kra"))

        // its own name in another case
        _ = try library.rename(other, to: "OTHER")
        #expect(names(in: library).count == 2)
        #expect(names(in: library).contains("OTHER.kra"))
        #expect(!names(in: library).contains("other.kra"))
    }
}

@Test func copyKeepsBothOnAClash() throws {
    try withLibrary { library in
        try withLibrary { outside in
            let source = try makeFile("Art.kra", in: outside.folder)
            let first = try library.copy(source)
            let second = try library.copy(source)
            #expect(exists(source))
            #expect(first != second)
            #expect(names(in: library).count == 2)
            #expect(try Data(contentsOf: first) == Data(contentsOf: source))
            #expect(try Data(contentsOf: second) == Data(contentsOf: source))

            // a file of the library's own is duplicated
            let duplicate = try library.copy(first)
            #expect(names(in: library).count == 3)
            #expect(try Data(contentsOf: duplicate) == Data(contentsOf: source))
            // the original lists before its copies
            #expect(library.files().first?.lastPathComponent == first.lastPathComponent)
        }
    }
}
