import SwiftUI
import KraKit

/// .kra layer docker
struct LayerList: View {
    /// Per level of group nesting.
    static let indent: CGFloat = 20

    @Binding var layers: [Layer]
    /// Read only, for thumbnails.
    let stack: LayerStack
    @Binding var selection: Layer.ID?
    /// Layer whose properties panel is open.
    @State private var expanded: Layer.ID?
    /// Groups showing their children.
    @State private var openGroups: Set<Layer.ID> = []

    var body: some View {
        // panel can be its own row
        //  the header row never changes size
        // while the panel row animates in and out underneath it.
        List(rows) { row in
            let isSelected = row.layer.id == selection
            let layer = binding(for: row.layer)
            Group {
                if row.isPanel {
                    LayerProperties(layer: layer, stack: stack)
                        .listRowSeparator(.hidden, edges: .top)
                } else {
                    LayerHeader(layer: layer, isSelected: isSelected,
                                isOpen: row.layer.children == nil ? nil : isOpen(row.layer.id))
                        // header and panel read as one block
                        .listRowSeparator(expanded == row.layer.id ? .hidden : .automatic,
                                          edges: .bottom)
                }
            }
            .padding(.leading, CGFloat(row.depth) * Self.indent)
            // the row's usual insets, applied by hand so the tint below can fill the cell
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            // Drawn in the row rather than with listRowBackground, which List doesn't
            // re-apply when only the background's properties change, leaving it stale.
            .background {
                RowBackground(label: layer.wrappedValue.colorLabel, isSelected: isSelected)
            }
            .contentShape(Rectangle())
            // panel rows only pass taps through to their own controls
            .gesture(TapGesture().onEnded { tap(row.layer.id) },
                     including: row.isPanel ? .subviews : .all)
            .listRowInsets(EdgeInsets())
        }
        .tint(.primary)
    }

    /// Visible rows, depth-first: each layer's header, its panel if open, then its
    /// children if it's an open group.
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

    /// Looked up by ID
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

    /// tapping selected layer toggles its properties panel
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

/// One row of the flattened layer tree.
private struct Row: Identifiable {
    struct ID: Hashable {
        let layer: Layer.ID
        let isPanel: Bool
    }

    let layer: Layer
    let depth: Int
    /// The properties panel under `layer`'s header, rather than the header itself.
    let isPanel: Bool

    var id: ID { ID(layer: layer.id, isPanel: isPanel) }
}

private extension [Layer] {
    /// Swaps in `layer` wherever its ID is in the tree.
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

private struct LayerHeader: View {
    @Binding var layer: Layer
    let isSelected: Bool
    /// Groups only: whether the children are showing.
    let isOpen: Binding<Bool>?

    var body: some View {
        HStack(spacing: 4) {
            ToggleIcon(isOn: $layer.visible, on: "eye", off: "eye.slash", label: "Visible")
            Label(layer.name, systemImage: layer.kind.symbol)
                .lineLimit(1)
            Spacer()
            Text(
                layer.opacityFraction,
                format: .percent.precision(.fractionLength(0))
            )
            // secondary gray is too faint on the selection gray
            .foregroundStyle(isSelected ? .primary : .secondary)
            ToggleIcon(isOn: $layer.locked, on: "lock.fill", off: "lock.open", label: "Locked")
            ToggleIcon(isOn: $layer.inheritsAlpha, on: "square.on.square.intersection.dashed",
                       label: "Inherit Alpha")
            if layer.kind == .paint {
                ToggleIcon(isOn: $layer.alphaLocked, on: "checkerboard.rectangle",
                           label: "Alpha Lock")
            } else {
                // Keeps the columns lined up across rows
                Color.clear.frame(width: ToggleIcon.size, height: ToggleIcon.size)
            }
            if let isOpen {
                DisclosureChevron(isOpen: isOpen)
            }
        }
        .foregroundStyle(.primary)
        .fontWeight(isSelected ? .bold : nil)
    }
}

private struct RowBackground: View {
    let label: Layer.ColorLabel
    let isSelected: Bool

    var body: some View {
        if isSelected {
            // neutral gray so the highlight never competes with the label colour,
            // which stays visible as a stripe
            Color(uiColor: .systemGray2)
                .overlay(alignment: .leading) {
                    if let color = label.color { color.frame(width: 5) }
                }
        } else if let color = label.color {
            // translucent over the system row background, so glass still shows through
            color.opacity(0.45)
        }
    }
}

/// Panel under the selected layer: thumbnail, name and colour label.
private struct LayerProperties: View {
    @Binding var layer: Layer
    let stack: LayerStack

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LayerThumbnail(layer: layer, stack: stack)
            VStack(alignment: .leading, spacing: 10) {
                // not focused until tapped
                TextField("Layer name", text: $layer.name)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                ColorLabelPicker(selection: $layer.colorLabel)
            }
        }
        .padding(.bottom, 4)
    }
}

private struct LayerThumbnail: View {
    static let side: CGFloat = 96

    let layer: Layer
    let stack: LayerStack

    var body: some View {
        let scale = Self.side / max(stack.size.width, stack.size.height, 1)
        LayerContent(layer: layer, stack: stack)
            .frame(width: stack.size.width * scale, height: stack.size.height * scale)
            .background(Checkerboard())
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            // fixed box so the name column lines up whatever the document's shape
            .frame(width: Self.side, height: Self.side)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Transparency pattern behind thumbnails.
private struct Checkerboard: View {
    var square: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            var dark = Path()
            let rows = Int((size.height / square).rounded(.up))
            let cols = Int((size.width / square).rounded(.up))
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    dark.addRect(CGRect(x: CGFloat(col) * square, y: CGFloat(row) * square,
                                        width: square, height: square))
                }
            }
            context.fill(dark, with: .color(Color(white: 0.85)))
        }
    }
}

private struct ColorLabelPicker: View {
    @Binding var selection: Layer.ColorLabel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Layer.ColorLabel.allCases) { label in
                Button {
                    selection = label
                } label: {
                    swatch(label)
                        .frame(width: 24, height: 24)
                        .padding(3)
                        .overlay {
                            if label == selection { Circle().strokeBorder(.primary, lineWidth: 2) }
                        }
                        .contentShape(Circle())
                }
                // borderless so only the swatch reacts, not the row
                .buttonStyle(.borderless)
                .accessibilityLabel(label.name)
                .accessibilityAddTraits(label == selection ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func swatch(_ label: Layer.ColorLabel) -> some View {
        if let color = label.color {
            Circle().fill(color)
        } else {
            Image(systemName: "circle.slash")
                .resizable()
                .foregroundStyle(.secondary)
        }
    }
}

/// Shows or hides a group's children, like List's own outline chevron.
private struct DisclosureChevron: View {
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            Image(systemName: "chevron.right")
                .fontWeight(.semibold)
                .foregroundStyle(.tint)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: ToggleIcon.size, height: ToggleIcon.size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isOpen ? "Collapse" : "Expand")
    }
}

/// tappable layer-property icon, dimmed when off
private struct ToggleIcon: View {
    static let size: CGFloat = 28

    @Binding var isOn: Bool
    let on: String
    var off: String?
    let label: String

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Image(systemName: isOn ? on : (off ?? on))
                .fontWeight(.regular)
                .opacity(isOn ? 1 : 0.3)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Rectangle())
        }
        // boorderless so only this icon reacts, not row
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private extension Layer.Kind {
    var symbol: String {
        switch self {
        case .paint: "paintbrush"
        case .group: "folder"
        case .generator: "wand.and.stars"
        case .adjustment: "slider.horizontal.3"
        case .clone: "square.on.square"
        case .file: "doc"
        case .shape: "skew"
        }
    }
}

private extension Layer.ColorLabel {
    /// Krita's label colours (KisNodeViewColorScheme); nil for no label.
    var color: Color? {
        let rgb: (Double, Double, Double)? = switch self {
        case .none: nil
        case .blue: (91, 173, 220)
        case .green: (151, 202, 63)
        case .yellow: (247, 229, 61)
        case .orange: (255, 170, 63)
        case .brown: (177, 102, 63)
        case .red: (238, 50, 51)
        case .purple: (191, 106, 209)
        case .grey: (118, 119, 114)
        }
        return rgb.map { Color(red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) }
    }

    var name: String {
        switch self {
        case .none: "No Label"
        default: "\(self)".capitalized
        }
    }
}
