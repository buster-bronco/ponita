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
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .contentShape(Rectangle())
            .onTapGesture { selection = layer.id }
            .listRowBackground(isSelected ? Color.accentColor : nil)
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
