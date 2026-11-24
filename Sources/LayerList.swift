import SwiftUI
import KraKit

/// .kra layer docker
struct LayerList: View {
    /// per level of group nesting
    static let indent: CGFloat = 20

    @Binding var stack: LayerStack
    /// colour for new fill layers, like Krita's foreground colour
    let fillColor: CGColor
    @Binding var selection: Layer.ID?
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
        List(rows) { row in
            let isSelected = row.layer.id == selection
            let layer = binding(for: row.layer)
            // content, selection card and label bar all step in by this
            let inset = CGFloat(row.depth) * Self.indent
            Group {
                if row.isPanel {
                    LayerDetail(layer: layer, stack: stack, editGenerator: row.layer.kind == .generator ? {
                        editingGenerator = GeneratorEdit(id: row.layer.id, original: row.layer.generator,
                                                         previousSelection: selection)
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
                title: edit.original == nil ? "New Fill Layer" : "Fill Layer",
                cancel: { cancel(edit) },
                done: {
                    // groups around the layer draw it into their backdrops too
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
        add(stack.layers, depth: 0)
        return rows
    }

    /// looked up by id
    private func binding(for layer: Layer) -> Binding<Layer> {
        Binding(
            get: { stack.layers.layer(id: layer.id) ?? layer },
            set: { stack.layers.replace($0) }
        )
    }

    /// looked up by id; reads a default once the layer is gone so a closing sheet can still draw
    private func generator(of id: Layer.ID) -> Binding<Layer.Generator> {
        Binding {
            stack.layers.layer(id: id)?.generator ?? .color(fillColor)
        } set: { generator in
            guard var layer = stack.layers.layer(id: id) else { return }
            layer.generator = generator
            stack.layers.replace(layer)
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
    /// a fill layer goes straight into the generator editor, like Krita's new fill layer dialog
    private func add(_ kind: Layer.Kind) {
        let previousSelection = selection
        withAnimation(.snappy) {
            let id = stack.add(kind, above: selection,
                               generator: kind == .generator ? .color(fillColor) : nil)
            openGroups.formUnion(stack.layers.ancestors(of: id) ?? [])
            selection = id
            expanded = nil
            if kind == .generator {
                editingGenerator = GeneratorEdit(id: id, original: nil, previousSelection: previousSelection)
            }
        }
    }

    /// puts back the generator, or removes a layer the add menu just made
    private func cancel(_ edit: GeneratorEdit) {
        if let original = edit.original {
            generator(of: edit.id).wrappedValue = original
        } else {
            withAnimation(.snappy) {
                stack.remove(edit.id)
                selection = edit.previousSelection
            }
        }
        editingGenerator = nil
    }

    /// removes a layer and everything in it
    /// a selection inside it moves like Krita's: to the layer below in the same parent,
    /// else the one above, else the parent
    private func delete(_ id: Layer.ID) {
        withAnimation(.snappy) {
            if let selected = selection,
               selected == id || stack.layers.ancestors(of: selected)?.contains(id) == true {
                let parent = stack.layers.ancestors(of: id)?.last
                let siblings = parent.flatMap { stack.layers.layer(id: $0)?.children } ?? stack.layers
                let index = siblings.firstIndex { $0.id == id } ?? 0
                let rest = siblings.filter { $0.id != id }
                // top first, so the layer below now sits at the deleted layer's index
                selection = rest.indices.contains(index) ? rest[index].id : rest.last?.id ?? parent
                expanded = nil
            }
            stack.remove(id)
        }
    }

    /// tapping the selected layer toggles its detail panel
    /// tapping another layer selects it
    private func tap(_ id: Layer.ID) {
        if id == selection {
            withAnimation(.snappy) { expanded = expanded == id ? nil : id }
        } else {
            selection = id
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
    /// restored on cancel; nil for a layer the add menu just made, which cancel removes
    let original: Layer.Generator?
    let previousSelection: Layer.ID?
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
