import SwiftUI

/// the marquee's row in the tool options bar
struct MarqueeOptions: View {
    @Binding var mode: SelectionMode
    let hasSelection: Bool
    /// the selected layer is a visible, unlocked paint layer
    let canCut: Bool
    let deselect: () -> Void
    let cut: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Picker("Lasso Mode", selection: $mode) {
                Text("Add").tag(SelectionMode.add)
                Text("Subtract").tag(SelectionMode.subtract)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            Button("Deselect", systemImage: "xmark.circle", action: deselect)
                .disabled(!hasSelection)
            Button("Cut to New Layer", systemImage: "scissors", action: cut)
                .disabled(!hasSelection || !canCut)
        }
        .labelStyle(.titleAndIcon)
    }
}
