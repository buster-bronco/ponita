import SwiftUI
import KraKit

struct LayerList: View {
    let layers: [Layer]
    @Binding var selection: Layer.ID?

    var body: some View {
        List(layers, children: \.children) { layer in
            let isSelected = layer.id == selection
            HStack {
                Label(layer.name, systemImage: layer.kind.symbol)
                Spacer()
                Text(
                    layer.opacityFraction,
                    format: .percent.precision(.fractionLength(0))
                )
                // secondary gray is too faint on the selection gray
                .foregroundStyle(isSelected ? .primary : .secondary)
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
