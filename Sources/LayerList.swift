import SwiftUI
import KraKit

/// .kra layer docker
struct LayerList: View {
    @Binding var layers: [Layer]
    @Binding var selection: Layer.ID?

    var body: some View {
        List($layers, children: \.children) { $layer in
            let isSelected = layer.id == selection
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
            }
            .foregroundStyle(.primary)
            .fontWeight(isSelected ? .bold : nil)
            .contentShape(Rectangle())
            .onTapGesture { selection = layer.id }
            // neutral gray so the highlight never competes with layer color labels
            .listRowBackground(isSelected ? Color(uiColor: .systemGray2) : nil)
        }
        .tint(.primary)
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
