import SwiftUI

/// brush preset picker; presets aren't editable yet
struct BrushList: View {
    let brushes: [Brush]
    @Binding var selection: Brush

    var body: some View {
        List(brushes) { brush in
            let isSelected = brush.id == selection.id
            HStack {
                Label(brush.name, systemImage: "paintbrush.pointed")
                    .lineLimit(1)
                Spacer()
                Text("\(Int(brush.diameter)) px")
                    // secondary gray is too faint on the selection gray
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .foregroundStyle(.primary)
            .fontWeight(isSelected ? .bold : nil)
            .contentShape(Rectangle())
            .onTapGesture { selection = brush }
            // same neutral highlight as the layer docker
            .listRowBackground(isSelected ? Color(uiColor: .systemGray2) : nil)
        }
        .tint(.primary)
    }
}
