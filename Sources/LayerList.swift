import SwiftUI
import KraKit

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

    var body: some View {
        // panel is its own row: header never resizes, panel animates in and out under it
        let stack = document.stack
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
                                isOpen: row.layer.children == nil ? nil : isOpen(row.layer.id))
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
            // clipped by the cell, so the glass has no seam where they meet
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
            .listRowInsets(EdgeInsets())
            // header and panel read as one block; only takes effect on the row's outermost view
            .listRowSeparator(row.isPanel || expanded == row.layer.id ? .hidden : .automatic,
                              edges: row.isPanel ? .top : .bottom)
            // so the popover's glass shows where a row has no backdrop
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
        .scrollContentBackground(.hidden)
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
                    let stack = document.stack
                    let ids = (stack.layers.ancestors(of: edit.id) ?? []) + [edit.id]
                    let rendered = ids.map { id in
                        stack.layers.layer(id: id).flatMap { LayerBackdrops.render($0, stack: stack) }
                    }
                    withAnimation(.easeOut(duration: 0.25)) {
                        for (id, image) in zip(ids, rendered) { backdrops[id] = image }
                    }
                    editingGenerator = nil
                })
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
