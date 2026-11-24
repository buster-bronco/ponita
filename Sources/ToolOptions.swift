import SwiftUI

/// the marquee's row in the tool options bar
struct MarqueeOptions: View {
    @Binding var mode: SelectionMode
    let hasSelection: Bool
    /// the selected layer is a visible, unlocked paint layer
    let canLift: Bool
    let deselect: () -> Void
    let cut: () -> Void
    let transform: () -> Void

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
            Group {
                Button("Cut to New Layer", systemImage: "scissors", action: cut)
                Button("Transform", systemImage: "arrow.up.left.and.arrow.down.right", action: transform)
            }
            .disabled(!hasSelection || !canLift)
        }
        .labelStyle(.titleAndIcon)
    }
}

/// the options row while transforming lifted pixels
struct TransformOptions: View {
    @Binding var lockWidth: Bool
    @Binding var lockHeight: Bool
    @Binding var flipX: Bool
    @Binding var flipY: Bool
    let cancel: () -> Void
    let apply: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Group {
                Toggle("Lock Width", systemImage: "arrow.left.and.right", isOn: $lockWidth)
                Toggle("Lock Height", systemImage: "arrow.up.and.down", isOn: $lockHeight)
                Toggle("Flip Horizontal",
                       systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                       isOn: $flipX)
                Toggle("Flip Vertical",
                       systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                       isOn: $flipY)
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            Button("Cancel", role: .cancel, action: cancel)
            Button("Apply", systemImage: "checkmark", action: apply)
                .labelStyle(.titleAndIcon)
                .fontWeight(.semibold)
        }
        .fixedSize()
    }
}
