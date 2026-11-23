import SwiftUI
import KraKit

struct LayerList: View {
    let layers: [Layer]

    var body: some View {
        List(layers, children: \.children) { layer in
            HStack {
                Label(layer.name, systemImage: layer.kind.symbol)
                Spacer()
                Text(
                    layer.opacityFraction, 
                    format: .percent.precision(.fractionLength(0))
                )

            }
        }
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