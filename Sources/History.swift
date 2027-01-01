import CoreGraphics
import KraKit

/// one undoable change to a document, already made by the time it's recorded
@MainActor
protocol Command {
    /// shown after "Undo"/"Redo", like "Opacity" or "Brush Stroke"
    var name: String { get }
    /// bytes held, counted against the history's memory budget
    var cost: Int { get }
    func apply(to document: Document)
    func revert(on document: Document)
}

/// linear undo/redo stacks; dropping the oldest steps past a step count or memory budget
@MainActor
struct History {
    static let maxSteps = 100
    static let maxBytes = 512 << 20

    private(set) var undos: [any Command] = []
    private(set) var redos: [any Command] = []
    /// undo count where the document matches its file; nil once no undo or redo gets back there
    private var clean: Int? = 0

    var isClean: Bool { clean == undos.count }

    mutating func markClean() { clean = undos.count }

    mutating func record(_ command: any Command) {
        if let clean, clean > undos.count { self.clean = nil }
        undos.append(command)
        redos.removeAll()
        var bytes = undos.reduce(0) { $0 + $1.cost }
        // always keeps the newest step, even if it alone is over budget
        while undos.count > 1, undos.count > Self.maxSteps || bytes > Self.maxBytes {
            bytes -= undos.removeFirst().cost
            clean = clean.flatMap { $0 > 0 ? $0 - 1 : nil }
        }
    }

    /// moves the newest step onto the redo stack and returns it for reverting
    mutating func undo() -> (any Command)? {
        guard let command = undos.popLast() else { return nil }
        redos.append(command)
        return command
    }

    /// moves the last undone step back onto the undo stack and returns it for applying
    mutating func redo() -> (any Command)? {
        guard let command = redos.popLast() else { return nil }
        undos.append(command)
        return command
    }
}

/// any change to the layer tree, as whole-stack snapshots
/// surfaces are references, so a snapshot keeps a removed layer's pixels alive for undo
struct LayerTreeEdit: Command {
    struct Snapshot {
        var stack: LayerStack
        var selection: Layer.ID?
    }

    let name: String
    let before: Snapshot
    let after: Snapshot
    let cost: Int

    init(name: String, before: Snapshot, after: Snapshot) {
        self.name = name
        self.before = before
        self.after = after
        // pixels of layers that exist on only one side are held here alone
        // an animated layer's id is in `frames` even when no keyframe shows
        let old = before.stack, new = after.stack
        let oldIDs = Set(old.surfaces.keys).union(old.frames.keys)
        let newIDs = Set(new.surfaces.keys).union(new.frames.keys)
        cost = oldIDs.symmetricDifference(newIDs).reduce(0) { total, id in
            let stack = oldIDs.contains(id) ? old : new
            let held = stack.frames[id].map { Array($0.values) } ?? stack.surfaces[id].map { [$0] } ?? []
            return total + held.reduce(0) { $0 + $1.byteCount }
        }
    }

    func apply(to document: Document) { document.restore(after) }
    func revert(on document: Document) { document.restore(before) }
}

/// a change to one surface's pixels
/// undo and redo both swap the tile with the surface, so it always holds the state to go back to
final class PixelEdit: Command {
    let name: String
    let surface: PaintSurface
    private var tile: PixelTile

    init(name: String, surface: PaintSurface, tile: PixelTile) {
        self.name = name
        self.surface = surface
        self.tile = tile
    }

    var cost: Int { tile.bytes.count }

    func apply(to document: Document) { surface.swap(&tile) }
    func revert(on document: Document) { surface.swap(&tile) }
}

/// a change of canvas size, moving every surface and the selection area with it
/// each way swaps the pixels off the canvas with the ones coming back, so `tiles` is always what's hidden
final class ResizeEdit: Command {
    let name = "Resize Canvas"
    /// the new canvas in the old one's pixels
    private let rect: CGRect
    private let oldSize: CGSize
    private var surfaces: [(surface: PaintSurface, tiles: [PixelTile])]
    private let oldArea: CGPath?
    private let newArea: CGPath?

    /// `surfaces` each with the pixels the new canvas reveals, in its own pixels
    init(to rect: CGRect, from document: Document, surfaces: [(surface: PaintSurface, tiles: [PixelTile])]) {
        self.rect = rect
        self.surfaces = surfaces
        oldSize = document.stack.size
        oldArea = document.selectionArea
        var move = CGAffineTransform(translationX: -rect.minX, y: -rect.minY)
        let area = oldArea?.copy(using: &move)?
            .intersection(CGPath(rect: CGRect(origin: .zero, size: rect.size), transform: nil))
        newArea = area?.boundingBoxOfPath.isEmpty == false ? area : nil
    }

    var cost: Int { surfaces.reduce(0) { $0 + $1.tiles.reduce(0) { $0 + $1.bytes.count } } }

    func apply(to document: Document) {
        move(document, to: rect)
        document.selectionArea = newArea
    }

    func revert(on document: Document) {
        move(document, to: CGRect(x: -rect.minX, y: -rect.minY, width: oldSize.width, height: oldSize.height))
        document.selectionArea = oldArea
    }

    private func move(_ document: Document, to rect: CGRect) {
        for i in surfaces.indices {
            surfaces[i].tiles = surfaces[i].surface.reframe(to: rect, revealing: surfaces[i].tiles)
        }
        document.reframed(to: rect)
    }
}

/// several commands as one step, reverted in reverse order
struct CommandGroup: Command {
    let name: String
    let commands: [any Command]

    var cost: Int { commands.reduce(0) { $0 + $1.cost } }

    func apply(to document: Document) {
        for command in commands { command.apply(to: document) }
    }

    func revert(on document: Document) {
        for command in commands.reversed() { command.revert(on: document) }
    }
}
