import SwiftUI
import KraKit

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

/// the fill tool's options, laid out like the brush bar; collapses to the fill mode's icon
struct FillBar: View {
    @Binding var options: FillOptions
    @AppStorage("fillBarExpanded") private var expanded = true
    @State private var showingMore = false
    @State private var showingLabels = false
    private let labels = Layer.ColorLabel.allCases.filter { $0 != .none }

    private var threshold: Binding<CGFloat> {
        Binding { CGFloat(options.region.threshold) } set: { options.region.threshold = Int($0.rounded()) }
    }

    private var spread: Binding<CGFloat> {
        Binding { CGFloat(options.region.spread) } set: { options.region.spread = Int($0.rounded()) }
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: expanded ? "chevron.down" : "chevron.up")
                    if !expanded { Image(systemName: options.mode.icon) }
                }
            }
            .accessibilityLabel(expanded ? "Hide Fill Controls" : "Show Fill Controls")
            if expanded {
                Picker("Fill Mode", selection: $options.mode) {
                    ForEach(FillMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .fixedSize()
                if options.mode != .selection {
                    HStack {
                        Text("Threshold")
                        Slider(value: threshold, in: 1...100)
                            .frame(width: 140)
                            .accessibilityLabel("Threshold")
                            .accessibilityValue("\(options.region.threshold)")
                        Text("\(options.region.threshold)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .trailing)
                    }
                    .fixedSize()
                    Menu {
                        Picker("Reference", selection: $options.reference) {
                            ForEach(FillReference.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: options.reference.icon)
                            Image(systemName: "chevron.up.chevron.down")
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("Reference")
                    .accessibilityValue(options.reference.title)
                    .fixedSize()
                    if options.reference == .labeled {
                        Button {
                            showingLabels.toggle()
                        } label: {
                            HStack(spacing: -6) {
                                ForEach(labels.filter(options.labels.contains)) { label in
                                    Circle().fill(label.color ?? .clear)
                                        .stroke(.background, lineWidth: 1.5)
                                        .frame(width: 18, height: 18)
                                }
                                if options.labels.isEmpty { Image(systemName: "circle.dashed") }
                            }
                        }
                        .accessibilityLabel("Labels Used")
                        .popover(isPresented: $showingLabels) {
                            ColorLabelPicker(labels: labels, isSelected: options.labels.contains) { label in
                                if options.labels.remove(label) == nil { options.labels.insert(label) }
                            }
                            .padding()
                            .presentationCompactAdaptation(.popover)
                        }
                    }
                    Button("More Fill Options", systemImage: "slider.horizontal.3") { showingMore.toggle() }
                        .labelStyle(.iconOnly)
                        .popover(isPresented: $showingMore) {
                            Form {
                                SliderRow(title: "Spread", value: spread, range: 0...100,
                                          text: "\(options.region.spread)%")
                                Toggle("Use Selection as Boundary", isOn: $options.useSelectionAsBoundary)
                            }
                            .frame(width: 380, height: 160)
                            .presentationCompactAdaptation(.popover)
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .tint(.primary)
    }
}
