import SwiftUI
import KraKit

/// .kra layer docker
struct LayerList: View {
    /// per level of group nesting
    static let indent: CGFloat = 20

    @Binding var layers: [Layer]
    /// read only, for thumbnails
    let stack: LayerStack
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

    var body: some View {
        // panel is its own row: header never resizes, panel animates in and out under it
        List(rows) { row in
            let isSelected = row.layer.id == selection
            let layer = binding(for: row.layer)
            // content, selection card and label bar all step in by this
            let inset = CGFloat(row.depth) * Self.indent
            Group {
                if row.isPanel {
                    LayerDetail(layer: layer, stack: stack)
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
        }
        .scrollContentBackground(.hidden)
        // cells match row heights so backgrounds fill them and header/panel halves line up
        .environment(\.defaultMinListRowHeight, 44)
        .tint(.primary)
        .task {
            let rendered = LayerBackdrops.render(layers, stack: stack)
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
        add(layers, depth: 0)
        return rows
    }

    /// looked up by id
    private func binding(for layer: Layer) -> Binding<Layer> {
        Binding(
            get: { layers.layer(id: layer.id) ?? layer },
            set: { layers.replace($0) }
        )
    }

    private func isOpen(_ id: Layer.ID) -> Binding<Bool> {
        Binding(
            get: { openGroups.contains(id) },
            set: { if $0 { openGroups.insert(id) } else { openGroups.remove(id) } }
        )
        .animation(.snappy)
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

private extension [Layer] {
    /// swaps in `layer` wherever its id is in the tree
    @discardableResult
    mutating func replace(_ layer: Layer) -> Bool {
        for i in indices {
            if self[i].id == layer.id {
                self[i] = layer
                return true
            }
            if self[i].children?.replace(layer) == true { return true }
        }
        return false
    }
}
