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

/// the brush tool's options: eraser mode, size and opacity; collapses to a size pill
struct BrushBar: View {
    @Binding var brush: Brush
    @Binding var erasing: Bool
    @AppStorage("brushBarExpanded") private var expanded = true

    var body: some View {
        // an erase preset erases regardless, so the toggle stays on
        let presetErases = brush.compositeOp == "erase"
        HStack(spacing: 12) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: expanded ? "chevron.down" : "chevron.up")
                    if !expanded {
                        Text("\(Int(brush.diameter.rounded())) px")
                            .monospacedDigit()
                    }
                }
            }
            .accessibilityLabel(expanded ? "Hide Brush Controls" : "Show Brush Controls")
            if expanded {
                BrushControls(brush: $brush)
                    .frame(width: 360)
            }
            Toggle("Eraser", systemImage: "eraser", isOn: presetErases ? .constant(true) : $erasing)
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .disabled(presetErases)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .tint(.primary)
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
