import BlendKit
import SwiftUI
import KraKit

/// fold-out under the selected layer: thumbnail, name, label, opacity, blend mode
struct LayerDetail: View {
    @Environment(Document.self) private var document
    @Binding var layer: Layer
    let stack: LayerStack
    /// opens the generator editor; nil for layers without one
    var editGenerator: (() -> Void)?
    @FocusState private var naming: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let editGenerator {
                Button(action: editGenerator) {
                    LayerThumbnail(layer: layer, stack: stack, isEditable: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit Fill")
            } else {
                LayerThumbnail(layer: layer, stack: stack)
            }
            VStack(alignment: .leading, spacing: 10) {
                // not focused until tapped
                TextField("Layer name", text: $layer.name)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    // every keystroke until the field lets go is one rename
                    .focused($naming)
                    .onChange(of: naming) {
                        if naming { document.beginEdit("Rename") } else { document.commitEdit() }
                    }
                    .onDisappear { if naming { document.commitEdit() } }
                ColorLabelPicker(isSelected: { $0 == layer.colorLabel }, choose: { layer.colorLabel = $0 })
                // one drag is one opacity change
                SliderRow(title: "Opacity", value: opacity, range: 0...1,
                          text: layer.opacityFraction.formatted(.percent.precision(.fractionLength(0)))) {
                    if $0 { document.beginEdit("Opacity") } else { document.commitEdit() }
                }
                // .kra ignores a pass-through group's blend mode
                if !layer.passThrough {
                    BlendModePicker(op: $layer.compositeOp)
                }
            }
        }
        .padding(.bottom, 4)
    }

    private var opacity: Binding<CGFloat> {
        Binding {
            CGFloat(layer.opacityFraction)
        } set: {
            layer.opacity = UInt8((min(max($0, 0), 1) * CGFloat(Layer.maxOpacity)).rounded())
        }
    }
}

/// blend modes, one submenu per section of Krita's menu
private struct BlendModePicker: View {
    @Binding var op: String

    var body: some View {
        let mode = BlendMode(krita: op)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                // SliderRow title width so controls line up
                Text("Blend")
                    .frame(width: 64, alignment: .leading)
                Menu {
                    ForEach(BlendMode.Category.allCases, id: \.self) { category in
                        Menu(category.rawValue) {
                            Picker(category.rawValue, selection: $op) {
                                ForEach(BlendMode.allCases.filter { $0.category == category }, id: \.self) {
                                    Text($0.name).tag($0.kritaID)
                                }
                            }
                            .pickerStyle(.inline)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(mode?.name ?? Self.name(op))
                        Image(systemName: "chevron.up.chevron.down")
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("Blend Mode")
                .accessibilityValue(mode?.name ?? Self.name(op))
                .fixedSize()
                Spacer()
            }
            // the file keeps the mode; ponita can't draw it yet
            if mode == nil {
                Text("Drawn as Normal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 72)
            }
        }
    }

    /// label for a mode BlendKit doesn't draw: "soft_light" to "Soft Light"
    static func name(_ op: String) -> String {
        op.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

struct LayerThumbnail: View {
    static let side: CGFloat = 96

    let layer: Layer
    let stack: LayerStack
    /// shows a badge and takes taps
    var isEditable = false

    var body: some View {
        let scale = Self.side / max(stack.size.width, stack.size.height, 1)
        LayerContent(layer: layer, stack: stack)
            .frame(width: stack.size.width * scale, height: stack.size.height * scale)
            .background(Checkerboard())
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            // on the image itself, so it sits on its corner for any document shape
            .overlay(alignment: .bottomTrailing) {
                if isEditable {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .padding(5)
                        .background(Chrome.fill, in: Circle())
                        .overlay { Circle().strokeBorder(Chrome.line) }
                        .padding(4)
                }
            }
            // fixed box so the name column lines up for any document shape
            // image sits top-leading, flush with the header's eye icon
            .frame(width: Self.side, height: Self.side, alignment: .topLeading)
            .allowsHitTesting(isEditable)
            .accessibilityHidden(!isEditable)
    }
}

/// transparency pattern behind thumbnails and the canvas
struct Checkerboard: View {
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

/// a row of label swatches; `isSelected` rings a swatch and tapping one calls `choose`
struct ColorLabelPicker: View {
    var labels = Layer.ColorLabel.allCases
    let isSelected: (Layer.ColorLabel) -> Bool
    let choose: (Layer.ColorLabel) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(labels) { label in
                Button {
                    choose(label)
                } label: {
                    swatch(label)
                        // shrinks when deep group nesting leaves too little width
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 24, maxHeight: 24)
                        .padding(3)
                        .overlay {
                            if isSelected(label) { Circle().strokeBorder(.primary, lineWidth: 2) }
                        }
                        .contentShape(Circle())
                }
                // borderless so only the swatch reacts
                .buttonStyle(.borderless)
                .accessibilityLabel(label.name)
                .accessibilityAddTraits(isSelected(label) ? .isSelected : [])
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

extension Layer.ColorLabel {
    /// .kra label colours (KisNodeViewColorScheme), nil for no label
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
