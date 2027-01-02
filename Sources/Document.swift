import CoreGraphics
import Foundation
import KraKit
import Observation

/// an open .kra: its layers, the selected layer, and the history of changes to them
@Observable @MainActor
final class Document {
    var stack: LayerStack
    /// not an undo step itself; layer tree edits restore it with the tree
    var selection: Layer.ID?
    /// the marquee's selected area in image pixels, changed through `select`
    var selectionArea: CGPath?
    /// the animation frame showing; not an undo step
    var time: Int {
        didSet { stack.seek(to: time) }
    }
    private(set) var history = History()
    /// colorspace id of a file KraKit can't save, like `CMYKA`; nothing can be edited then
    let readOnly: String?
    /// the file's flattened image, drawn in place of the layers of a read-only file
    let preview: CGImage?
    /// false for a file with vector shapes KraKit can't move
    let canResize: Bool

    /// each entry's surface and revision as last saved, by layer filename or keyframe frame
    private var saved: [String: (surface: PaintSurface, revision: Int)]
    /// the canvas's top-left in the pixels of the canvas first opened, and where the file has it
    private var origin = (x: 0, y: 0)
    private var savedOrigin = (x: 0, y: 0)
    /// the layer the file marks selected
    private var savedSelection: Layer.ID?

    /// a continuous change in progress (slider drag, rename, generator sheet): its name and starting state
    private var session: (name: String, before: LayerTreeEdit.Snapshot)?

    init(stack: LayerStack, selection: Layer.ID?, readOnly: String? = nil, preview: CGImage? = nil,
         canResize: Bool = true) {
        self.stack = stack
        self.selection = selection
        self.readOnly = readOnly
        self.preview = preview
        self.canResize = canResize
        self.time = stack.animation?.currentTime ?? 0
        self.saved = stack.entries.mapValues { ($0, $0.revision) }
        self.savedSelection = stack.layers.selectedID
    }

    var hasUnsavedChanges: Bool { !history.isClean || session != nil }
    var selectionUnsaved: Bool { selection != savedSelection }

    /// writes the document over the file at `url`, keeping what ponita doesn't edit; a `copy` leaves the document unsaved
    func save(to url: URL, copy: Bool = false) async throws {
        commitEdit()
        let entries = stack.entries
        let saving = entries.mapValues { ($0, $0.revision) }
        let changed = entries.filter { name, surface in
            saved[name].map { $0.surface !== surface || $0.revision != surface.revision } ?? true
        }
        var animation = stack.animation
        animation?.currentTime = time
        let origin = origin
        let save = KraSave(x: origin.x - savedOrigin.x, y: origin.y - savedOrigin.y,
                           width: Int(stack.size.width), height: Int(stack.size.height),
                           layers: Self.marking(stack.layers, selected: selection), animation: animation,
                           pixels: changed.mapValues(\.snapshot), merged: stack.render())
        try await Task.detached { try KraArchive.save(save, to: url, from: url) }.value
        guard !copy else { return }
        saved = saving
        savedOrigin = origin
        savedSelection = selection
        history.markClean()
    }

    /// writes only the selected layer and frame over the file at `url`, keeping its pixels and merged image
    func saveSelection(to url: URL) async throws {
        var animation = stack.animation
        animation?.currentTime = time
        let save = KraSave(width: Int(stack.size.width), height: Int(stack.size.height),
                           layers: Self.marking(stack.layers, selected: selection), animation: animation,
                           pixels: [:], merged: nil)
        try await Task.detached { try KraArchive.save(save, to: url, from: url) }.value
        savedSelection = selection
    }

    private static func marking(_ layers: [Layer], selected id: Layer.ID?) -> [Layer] {
        layers.map { layer in
            var layer = layer
            layer.selected = layer.id == id
            layer.children = layer.children.map { marking($0, selected: id) }
            return layer
        }
    }

    var canUndo: Bool { session == nil && !history.undos.isEmpty }
    var canRedo: Bool { session == nil && !history.redos.isEmpty }
    var undoName: String? { history.undos.last?.name }
    var redoName: String? { history.redos.last?.name }

    func undo() {
        guard session == nil, let command = history.undo() else { return }
        command.revert(on: self)
    }

    func redo() {
        guard session == nil, let command = history.redo() else { return }
        command.apply(to: self)
    }

    /// for changes made outside the layer tree, like brush strokes
    func record(_ command: any Command) {
        history.record(command)
    }

    /// replaces the selection area as one undo step
    func select(_ area: CGPath?) {
        guard area != selectionArea else { return }
        record(SelectionEdit(before: selectionArea, after: area))
        selectionArea = area
    }

    // MARK: canvas size

    /// makes the canvas cover `rect`, whole pixels of the current one, as one undo step
    /// saves to `url` first, so the file holds what ends up off the canvas; new areas are filled from it
    /// throws with the canvas unchanged
    func resize(to rect: CGRect, url: URL) async throws {
        commitEdit()
        if hasUnsavedChanges { try await save(to: url) }
        let old = CGRect(origin: .zero, size: stack.size).offsetBy(dx: -rect.minX, dy: -rect.minY)
        let strips = CGRect(origin: .zero, size: rect.size).strips(around: old)
        var surfaces: [(surface: PaintSurface, tiles: [PixelTile])] = []
        if strips.isEmpty {
            surfaces = stack.entries.values.map { ($0, []) }
        } else {
            let file = try await Task.detached {
                try KraArchive(url: url).document().reframed(x: Int(rect.minX), y: Int(rect.minY),
                                                             width: Int(rect.width), height: Int(rect.height))
            }.value
            for (name, surface) in stack.entries {
                let image = try await Task.detached { try KraArchive(url: url).image(of: name, in: file) }.value
                let tiles = strips.compactMap { surface.tile(from: image, in: $0) }.filter { !$0.isClear }
                surfaces.append((surface, tiles))
            }
        }
        let edit = ResizeEdit(to: rect, from: self, surfaces: surfaces)
        edit.apply(to: self)
        record(edit)
    }

    /// follows the surfaces onto a canvas covering `rect` of this one
    func reframed(to rect: CGRect) {
        stack.size = rect.size
        origin.x += Int(rect.minX)
        origin.y += Int(rect.minY)
    }

    // MARK: layer tree edits

    private var snapshot: LayerTreeEdit.Snapshot {
        LayerTreeEdit.Snapshot(stack: stack, selection: selection)
    }

    func restore(_ snapshot: LayerTreeEdit.Snapshot) {
        stack = snapshot.stack
        // the snapshot shows the frame from when it was taken
        stack.seek(to: time)
        selection = snapshot.selection
        if stack.animation == nil { time = 0 }
    }

    /// where a stroke on the selected layer should land
    /// on a timeline, a stroke at a frame with no keyframe of the layer's own makes one there,
    /// copying the frame showing, except at frame 0 of a static layer
    /// `keyEdit` is that change, for the stroke to record with its pixels as one step
    func strokeTarget() -> (surface: PaintSurface, keyEdit: LayerTreeEdit?)? {
        guard let id = selection, stack.layers.paintableIDs.contains(id),
              let layer = stack.layers.layer(id: id) else { return nil }
        let makesKey = stack.animation != nil
            && (layer.isAnimated ? !stack.hasKeyframe(on: id, at: time) : time != 0)
        guard makesKey else { return stack.paintTarget(for: id).map { ($0, nil) } }
        let before = snapshot
        guard let surface = stack.addKeyframe(on: id, at: time, copying: true) else { return nil }
        return (surface, LayerTreeEdit(name: "Brush Stroke", before: before, after: snapshot))
    }

    /// records a stroke or fill's pixels with the keyframe `strokeTarget` made for it, as one step
    /// pixels first, so undo takes a new keyframe away before them
    func recordPaint(_ name: String, surface: PaintSurface, tile: PixelTile?, keyEdit: LayerTreeEdit?) {
        var commands: [any Command] = []
        if let tile { commands.append(PixelEdit(name: name, surface: surface, tile: tile)) }
        if let keyEdit { commands.append(keyEdit) }
        if commands.count > 1 {
            record(CommandGroup(name: name, commands: commands))
        } else if let command = commands.first {
            record(command)
        }
    }

    /// makes `change` to `stack` and `selection` one undo step
    /// inside a session it becomes part of that session's step instead
    @discardableResult
    func edit<Result>(_ name: String, _ change: () -> Result) -> Result {
        if session != nil { return change() }
        let before = snapshot
        let result = change()
        record(name, from: before)
        return result
    }

    /// makes `change` to the layer tree and to pixels one undo step
    /// `change` returns the pixel edits it made; undo takes the tree back first, then the pixels
    func editPixels(_ name: String, _ change: () -> [PixelEdit]) {
        let before = snapshot
        var commands: [any Command] = change()
        let after = snapshot
        if after.stack.layers != before.stack.layers {
            commands.append(LayerTreeEdit(name: name, before: before, after: after))
        }
        guard !commands.isEmpty else { return }
        history.record(CommandGroup(name: name, commands: commands))
    }

    /// starts gathering edits into one step, until `commitEdit` or `cancelEdit`
    func beginEdit(_ name: String) {
        // a session left open by a view that went away before ending it
        commitEdit()
        session = (name, snapshot)
    }

    func commitEdit() {
        guard let session else { return }
        self.session = nil
        record(session.name, from: session.before)
    }

    /// puts back everything since `beginEdit`, leaving no step
    func cancelEdit() {
        guard let session else { return }
        self.session = nil
        restore(session.before)
    }

    /// selection-only changes aren't steps
    private func record(_ name: String, from before: LayerTreeEdit.Snapshot) {
        let after = snapshot
        guard after.stack.layers != before.stack.layers
                || after.stack.animation != before.stack.animation else { return }
        history.record(LayerTreeEdit(name: name, before: before, after: after))
    }
}
