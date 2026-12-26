import SwiftUI
import KraKit
import UniformTypeIdentifiers

/// .kra layer docker
struct LayerList: View {
    /// per level of group nesting
    static let indent: CGFloat = 20

    @Environment(Document.self) private var document
    /// colour for new fill layers, like Krita's foreground colour
    let fillColor: CGColor
    /// layer whose detail panel is open
    @State private var expanded: Layer.ID?
    /// groups showing their children
    @State private var openGroups: Set<Layer.ID> = []
    /// blurred render of each layer behind its row, rebuilt each time the docker opens
    @State private var backdrops: [Layer.ID: CGImage] = [:]
    /// measured on the selected layer, to lay the backdrop across header and panel
    @State private var headerHeight: CGFloat = 44
    /// seeded with the expected size so the first expand doesn't jump
    @State private var panelHeight: CGFloat = LayerThumbnail.side + 16
    /// fill layer in the generator editor
    @State private var editingGenerator: GeneratorEdit?
    /// layer being dragged
    @State private var dragging: Layer.ID?
    /// where the drag in progress would land
    @State private var dropTarget: DropTarget?
    /// folded group a drag is hovering over, opening when the task finishes
    @State private var spring: (id: Layer.ID, task: Task<Void, Never>)?
    /// bumped each time a drag springs a group open, for its haptic
    @State private var springOpens = 0

    var body: some View {
        // panel is its own row: header never resizes, panel animates in and out under it
        let stack = document.stack
        let showsAnimation = stack.layers.flattened.contains(where: \.isAnimated)
        List(rows) { row in
            let isSelected = row.layer.id == document.selection
            let layer = binding(for: row.layer)
            // content, selection card and label bar all step in by this
            let inset = CGFloat(row.depth) * Self.indent
            Group {
                if row.isPanel {
                    LayerDetail(layer: layer, stack: stack, editGenerator: row.layer.kind == .generator ? {
                        document.beginEdit("Fill")
                        editingGenerator = GeneratorEdit(id: row.layer.id, isNew: false)
                    } : nil)
                } else {
                    LayerHeader(layer: layer, isSelected: isSelected,
                                isOpen: row.layer.children == nil ? nil : isOpen(row.layer.id),
                                showsAnimation: showsAnimation)
                }
            }
            .padding(.leading, inset)
            // the row's usual insets, applied by hand so the tint below can fill the cell
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            // minWidth pins the cell width even when the panel's content is wider, so header and
            // panel backgrounds line up at any depth
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard isSelected else { return }
                if row.isPanel { panelHeight = height } else { headerHeight = height }
            }
            // drawn in the row since List doesn't re-apply listRowBackground on property changes
            // when open, header and panel each draw the whole block pinned to their own edge,
            // clipped by the cell, so the card has no seam where they meet
            .background(alignment: row.isPanel ? .bottom : .top) {
                LayerRowBackground(label: layer.wrappedValue.colorLabel,
                                   backdrop: backdrops[row.layer.id], aspect: stack.size,
                                   inset: inset, isSelected: isSelected)
                    .frame(height: expanded == row.layer.id ? headerHeight + panelHeight : nil)
            }
            .contentShape(Rectangle())
            // panel rows only pass taps through to their own controls
            .gesture(TapGesture().onEnded { tap(row.layer.id) },
                     including: row.isPanel ? .subviews : .all)
            .overlay {
                if let dropTarget, dropTarget.row == row.id {
                    DropIndicator(place: dropTarget.place, inset: inset,
                                  isOpenGroup: openGroups.contains(row.layer.id))
                }
            }
            .background {
                // panel rows keep long presses for their own controls
                LayerCellDragDrop(id: row.isPanel ? nil : row.layer.id,
                                  lift: { dragging = $0 },
                                  update: { dragUpdated(over: row, at: $0) },
                                  exit: { dragExited(row) },
                                  perform: { drop(on: row) },
                                  end: endDrag)
            }
            .listRowInsets(EdgeInsets())
            // header and panel read as one block; only takes effect on the row's outermost view
            .listRowSeparator(row.isPanel || expanded == row.layer.id ? .hidden : .automatic,
                              edges: row.isPanel ? .top : .bottom)
            // so the window shows where a row has no backdrop
            .listRowBackground(Color.clear)
            // full swipe off so a long drag only reveals the button
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !row.isPanel {
                    Button("Delete", systemImage: "trash", role: .destructive) { delete(row.layer.id) }
                        // swipe buttons fill with the tint, and the list's primary tint is white in dark mode
                        .tint(.red)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .sensoryFeedback(.impact, trigger: springOpens)
        // cells match row heights so backgrounds fill them and header/panel halves line up
        .environment(\.defaultMinListRowHeight, 44)
        .tint(.primary)
        .safeAreaInset(edge: .bottom) {
            HStack {
                AddLayerMenu(add: add)
                Spacer()
            }
            // the list's tint doesn't reach its safe area inset
            .tint(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Chrome.fill)
            .overlay(alignment: .top) { Divider() }
            // drops here go below the bottom root layer, the only way out of an open group at the end
            .overlay(alignment: .top) {
                if let dropTarget, dropTarget.row == nil {
                    // lined up with the rows' root-level insertion lines
                    Capsule()
                        .fill(.primary)
                        .frame(height: 3)
                        .padding(.horizontal, 4)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            // outside the List, so SwiftUI's drop handling works here
            .onDrop(of: [.ponitaLayer], delegate: BarDropDelegate(
                update: { dragUpdated(over: nil, at: 0) },
                exit: { dragExited(nil) },
                perform: { drop(on: nil) }))
        }
        .sheet(item: $editingGenerator) { edit in
            GeneratorEditor(
                generator: generator(of: edit.id),
                title: edit.isNew ? "New Fill Layer" : "Fill Layer",
                cancel: {
                    // drops a layer the add menu just made, along with its selection
                    withAnimation(.snappy) { document.cancelEdit() }
                    editingGenerator = nil
                },
                done: {
                    document.commitEdit()
                    // groups around the layer draw it into their backdrops too
                    rerenderBackdrops((document.stack.layers.ancestors(of: edit.id) ?? []) + [edit.id])
                    editingGenerator = nil
                })
        }
        // groups around the selection start open so its row shows
        .onAppear {
            if let selection = document.selection {
                openGroups.formUnion(document.stack.layers.ancestors(of: selection) ?? [])
            }
        }
        .task {
            let rendered = LayerBackdrops.render(stack.layers, stack: stack)
            withAnimation(.easeOut(duration: 0.25)) { backdrops = rendered }
        }
        // a rename still in progress when the docker closes
        .onDisappear { document.commitEdit() }
    }

    /// visible rows depth-first: header, panel if open, then children of open groups
    private var rows: [Row] {
        var rows: [Row] = []
        func add(_ layers: [Layer], depth: Int) {
            for layer in layers {
                rows.append(Row(layer: layer, depth: depth, isPanel: false))
                if expanded == layer.id {
                    rows.append(Row(layer: layer, depth: depth, isPanel: true))
                }
                if let children = layer.children, openGroups.contains(layer.id) {
                    add(children, depth: depth + 1)
                }
            }
        }
        add(document.stack.layers, depth: 0)
        return rows
    }

    /// looked up by id; each change is an undo step named for what changed
    private func binding(for layer: Layer) -> Binding<Layer> {
        Binding {
            document.stack.layers.layer(id: layer.id) ?? layer
        } set: { new in
            let old = document.stack.layers.layer(id: layer.id) ?? layer
            let name = old.visible != new.visible ? "Visibility"
                : old.locked != new.locked ? "Lock"
                : old.inheritsAlpha != new.inheritsAlpha ? "Inherit Alpha"
                : old.alphaLocked != new.alphaLocked ? "Alpha Lock"
                : old.colorLabel != new.colorLabel ? "Color Label"
                : old.compositeOp != new.compositeOp ? "Blend Mode"
                : old.opacity != new.opacity ? "Opacity"
                : old.name != new.name ? "Rename"
                : "Layer Properties"
            document.edit(name) { document.stack.layers.replace(new) }
        }
    }

    /// looked up by id; reads a default once the layer is gone so a closing sheet can still draw
    private func generator(of id: Layer.ID) -> Binding<Layer.Generator> {
        Binding {
            document.stack.layers.layer(id: id)?.generator ?? .color(fillColor)
        } set: { generator in
            guard var layer = document.stack.layers.layer(id: id) else { return }
            layer.generator = generator
            document.edit("Fill") { document.stack.layers.replace(layer) }
        }
    }

    private func isOpen(_ id: Layer.ID) -> Binding<Bool> {
        Binding(
            get: { openGroups.contains(id) },
            set: { if $0 { openGroups.insert(id) } else { openGroups.remove(id) } }
        )
        .animation(.snappy)
    }

    /// adds above the selection, selects the new layer and opens the groups around it
    /// a fill layer goes straight into the generator editor, like Krita's new fill layer dialog,
    /// and only becomes an undo step when the editor is done
    private func add(_ kind: Layer.Kind) {
        if kind == .generator { document.beginEdit("Add Fill Layer") }
        withAnimation(.snappy) {
            let id = document.edit("Add Layer") {
                let id = document.stack.add(kind, above: document.selection,
                                            generator: kind == .generator ? .color(fillColor) : nil)
                document.selection = id
                return id
            }
            openGroups.formUnion(document.stack.layers.ancestors(of: id) ?? [])
            expanded = nil
            if kind == .generator {
                editingGenerator = GeneratorEdit(id: id, isNew: true)
            }
        }
    }

    /// removes a layer and everything in it
    /// a selection inside it moves like Krita's: to the layer below in the same parent,
    /// else the one above, else the parent
    private func delete(_ id: Layer.ID) {
        withAnimation(.snappy) {
            document.edit("Delete Layer") {
                let layers = document.stack.layers
                if let selected = document.selection,
                   selected == id || layers.ancestors(of: selected)?.contains(id) == true {
                    let parent = layers.ancestors(of: id)?.last
                    let siblings = parent.flatMap { layers.layer(id: $0)?.children } ?? layers
                    let index = siblings.firstIndex { $0.id == id } ?? 0
                    let rest = siblings.filter { $0.id != id }
                    // top first, so the layer below now sits at the deleted layer's index
                    document.selection = rest.indices.contains(index) ? rest[index].id : rest.last?.id ?? parent
                    expanded = nil
                }
                document.stack.remove(id)
            }
        }
    }

    /// redraws these layers' backdrops, fading in the new ones
    private func rerenderBackdrops(_ ids: [Layer.ID]) {
        let stack = document.stack
        let rendered = ids.map { id in
            stack.layers.layer(id: id).flatMap { LayerBackdrops.render($0, stack: stack) }
        }
        withAnimation(.easeOut(duration: 0.25)) {
            for (id, image) in zip(ids, rendered) { backdrops[id] = image }
        }
    }

    /// picks the slot under a drag at `y` in `row`, or below the bottom root layer when `row` is nil
    /// shows it and springs open a folded group held over long enough; false where it can't drop
    private func dragUpdated(over row: Row?, at y: CGFloat) -> Bool {
        let layers = document.stack.layers
        let place: LayerPlacement? = if let row {
            if row.isPanel {
                // the slot under a panel is the first child of an open group, or the layer's next sibling
                row.layer.kind == .group && openGroups.contains(row.layer.id) ? .into(row.layer.id) : .below(row.layer.id)
            } else if row.layer.kind == .group {
                // a group's middle is inside it; under an open group's header is its first child
                y < headerHeight * 0.25 ? .above(row.layer.id)
                    : y > headerHeight * 0.75 && !openGroups.contains(row.layer.id) ? .below(row.layer.id)
                    : .into(row.layer.id)
            } else {
                y < headerHeight / 2 ? .above(row.layer.id) : .below(row.layer.id)
            }
        } else {
            layers.last.map { .below($0.id) }
        }
        // nowhere inside the dragged layer itself
        guard let dragging, let place, place.target != dragging,
              layers.ancestors(of: place.target)?.contains(dragging) == false else {
            dropTarget = nil
            spring?.task.cancel()
            spring = nil
            return false
        }
        let target = DropTarget(row: row?.id, place: place)
        if dropTarget != target {
            withAnimation(.snappy(duration: 0.15)) { dropTarget = target }
        }
        if case .into(let group) = place, !openGroups.contains(group) {
            if spring?.id != group {
                spring?.task.cancel()
                spring = (group, Task {
                    try? await Task.sleep(for: .seconds(0.6))
                    guard !Task.isCancelled else { return }
                    withAnimation(.snappy) { _ = openGroups.insert(group) }
                    springOpens += 1
                    spring = nil
                })
            }
        } else {
            spring?.task.cancel()
            spring = nil
        }
        return true
    }

    /// another row may already have taken over the target as the drag moved onto it
    private func dragExited(_ row: Row?) {
        if dropTarget?.row == row?.id { dropTarget = nil }
        if let row, spring?.id == row.layer.id {
            spring?.task.cancel()
            spring = nil
        }
    }

    /// clears the drop slot and any pending spring, whether the drag dropped or was cancelled
    private func endDrag() {
        dragging = nil
        dropTarget = nil
        spring?.task.cancel()
        spring = nil
    }

    /// moves the dragged layer to the slot shown, as one undo step, and selects it
    private func drop(on row: Row?) -> Bool {
        defer { endDrag() }
        guard let dragging, let dropTarget, dropTarget.row == row?.id else { return false }
        let from = document.stack.layers.ancestors(of: dragging) ?? []
        withAnimation(.snappy) {
            document.edit("Move Layer") {
                document.stack.layers.move(dragging, to: dropTarget.place)
                document.selection = dragging
            }
            if expanded != dragging { expanded = nil }
            openGroups.formUnion(document.stack.layers.ancestors(of: dragging) ?? [])
        }
        // groups draw their children into their backdrops
        let to = document.stack.layers.ancestors(of: dragging) ?? []
        rerenderBackdrops(Array(Set(from + to)))
        return true
    }

    /// tapping the selected layer toggles its detail panel
    /// tapping another layer selects it
    private func tap(_ id: Layer.ID) {
        if id == document.selection {
            withAnimation(.snappy) { expanded = expanded == id ? nil : id }
        } else {
            document.selection = id
            expanded = nil
        }
    }
}

/// one row of the flattened layer tree
private struct Row: Identifiable {
    struct ID: Hashable {
        let layer: Layer.ID
        let isPanel: Bool
    }

    let layer: Layer
    let depth: Int
    /// the detail panel under `layer`'s header
    let isPanel: Bool

    var id: ID { ID(layer: layer.id, isPanel: isPanel) }
}

/// slot a drag would drop into; `row` is nil for the bar under the list
private struct DropTarget: Equatable {
    let row: Row.ID?
    let place: LayerPlacement
}

/// hands drags over the bar under the list to the docker
private struct BarDropDelegate: DropDelegate {
    let update: () -> Bool
    let exit: () -> Void
    let perform: () -> Bool

    func dropEntered(info: DropInfo) { _ = update() }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: update() ? .move : .forbidden) }
    func dropExited(info: DropInfo) { exit() }
    func performDrop(info: DropInfo) -> Bool { perform() }
}

/// insertion line on a row's top or bottom edge, or an outline round a folded group taking the drop
private struct DropIndicator: View {
    let place: LayerPlacement
    /// the row's group-depth indent
    let inset: CGFloat
    let isOpenGroup: Bool

    var body: some View {
        switch place {
        case .into where !isOpenGroup:
            // matches the selection card in LayerRowBackground
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.tint, lineWidth: 2)
                .padding(EdgeInsets(top: 3, leading: inset + 4, bottom: 3, trailing: 4))
                .allowsHitTesting(false)
        default:
            let isTop = if case .above = place { true } else { false }
            let isFirstChild = if case .into = place { true } else { false }
            Capsule()
                .fill(.tint)
                .frame(height: 3)
                .padding(.leading, inset + 4 + (isFirstChild ? LayerList.indent : 0))
                .padding(.trailing, 4)
                .frame(maxHeight: .infinity, alignment: isTop ? .top : .bottom)
                .allowsHitTesting(false)
        }
    }
}

/// drags layers out of and drops them onto a List cell through UIKit
/// List takes over drags begun by onDrag in its rows and answers drops on them itself, refusing
/// them, so both interactions go on the cell, below the List's own in the view tree
private struct LayerCellDragDrop: UIViewRepresentable {
    /// nil on rows that don't lift; List reuses cells, so this also takes the lift away from a reused cell
    let id: Layer.ID?
    let lift: (Layer.ID) -> Void
    /// with the drag's height in the cell; false where it can't drop
    let update: (CGFloat) -> Bool
    let exit: () -> Void
    let perform: () -> Bool
    /// after the drag this cell lifted drops or is cancelled
    let end: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CellFinder {
        let view = CellFinder()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: CellFinder, context: Context) {
        context.coordinator.row = self
        view.claimCell()
    }

    @MainActor
    final class Coordinator: NSObject, UIDragInteractionDelegate, UIDropInteractionDelegate {
        var row: LayerCellDragDrop?

        func dragInteraction(_ interaction: UIDragInteraction,
                             itemsForBeginning session: UIDragSession) -> [UIDragItem] {
            guard let row, let id = row.id else { return [] }
            row.lift(id)
            let provider = NSItemProvider(item: id.uuidString as NSString,
                                          typeIdentifier: UTType.ponitaLayer.identifier)
            return [UIDragItem(itemProvider: provider)]
        }

        func dragInteraction(_ interaction: UIDragInteraction,
                             sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
            true
        }

        func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession,
                             didEndWith operation: UIDropOperation) {
            row?.end()
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            session.hasItemsConforming(toTypeIdentifiers: [UTType.ponitaLayer.identifier])
        }

        func dropInteraction(_ interaction: UIDropInteraction,
                             sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            guard let cell = interaction.view, let row else { return UIDropProposal(operation: .cancel) }
            return UIDropProposal(operation: row.update(session.location(in: cell).y) ? .move : .forbidden)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
            row?.exit()
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            _ = row?.perform()
        }
    }

    /// puts its coordinator's interactions on the List cell it sits in, replacing a reused cell's old ones
    final class CellFinder: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            claimCell()
        }

        func claimCell() {
            guard let coordinator,
                  let cell = sequence(first: self, next: \.superview).first(where: { $0 is UICollectionViewCell })
            else { return }
            let ours = cell.interactions.filter { interaction in
                switch interaction {
                case let drag as UIDragInteraction: drag.delegate is Coordinator
                case let drop as UIDropInteraction: drop.delegate is Coordinator
                default: false
                }
            }
            let claimed = ours.contains { interaction in
                switch interaction {
                case let drag as UIDragInteraction: drag.delegate === coordinator
                case let drop as UIDropInteraction: drop.delegate === coordinator
                default: false
                }
            }
            guard !claimed else { return }
            ours.forEach(cell.removeInteraction)
            let drag = UIDragInteraction(delegate: coordinator)
            // off by default on iPhone
            drag.isEnabled = true
            cell.addInteraction(drag)
            cell.addInteraction(UIDropInteraction(delegate: coordinator))
        }
    }
}

extension UTType {
    /// a layer dragged within the docker
    static let ponitaLayer = UTType(exportedAs: "com.ponita.layer")
}

private struct GeneratorEdit: Identifiable {
    let id: Layer.ID
    /// made by the add menu, so cancel removes it
    let isNew: Bool
}

/// layer kinds the docker can add
private struct AddLayerMenu: View {
    let add: (Layer.Kind) -> Void

    var body: some View {
        Menu {
            Button(Layer.defaultName(for: .paint), systemImage: Layer.Kind.paint.symbol) { add(.paint) }
            Button(Layer.defaultName(for: .group), systemImage: Layer.Kind.group.symbol) { add(.group) }
            Button(Layer.defaultName(for: .generator), systemImage: Layer.Kind.generator.symbol) {
                add(.generator)
            }
        } label: {
            Label("Add Layer", systemImage: "plus")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 44, height: 44)
        }
    }
}
