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
            let isErasing = presetErases || erasing
            Button {
                erasing.toggle()
            } label: {
                Image(systemName: isErasing ? "eraser.fill" : "eraser")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .foregroundStyle(isErasing ? Color(uiColor: .systemBackground) : .primary)
                    .background(isErasing ? Color.primary : .clear, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Eraser")
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(isErasing ? "On" : "Off")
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

    private var closeGap: Binding<CGFloat> {
        Binding { CGFloat(options.region.gap) } set: { options.region.gap = Int($0.rounded()) }
    }

    private var boundaryColor: Binding<CGColor> {
        Binding {
            let bytes = withUnsafeBytes(of: options.boundaryColor.littleEndian) { $0.map { CGFloat($0) / 255 } }
            return CGColor(srgbRed: bytes[0], green: bytes[1], blue: bytes[2], alpha: 1)
        } set: { color in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let rgb = color.converted(to: space, intent: .defaultIntent, options: nil)?.components,
                  rgb.count >= 3 else { return }
            let bytes = rgb.prefix(3).map { UInt32((min(max($0, 0), 1) * 255).rounded()) }
            options.boundaryColor = bytes[0] | bytes[1] << 8 | bytes[2] << 16 | 0xFF00_0000
        }
    }

    private var grow: Binding<CGFloat> {
        Binding { CGFloat(options.region.grow) } set: { options.region.grow = Int($0.rounded()) }
    }

    private var feather: Binding<CGFloat> {
        Binding { CGFloat(options.region.feather) } set: { options.region.feather = Int($0.rounded()) }
    }

    private var gap: Binding<CGFloat> {
        Binding { CGFloat(options.lasso.gap) } set: { options.lasso.gap = Int($0.rounded()) }
    }

    private var autoExpand: Binding<Bool> {
        Binding { options.lasso.expand == nil } set: { options.lasso.expand = $0 ? nil : options.lasso.reach }
    }

    private var expand: Binding<CGFloat> {
        Binding { CGFloat(options.lasso.reach) } set: { options.lasso.expand = Int($0.rounded()) }
    }

    private var lineThreshold: Binding<CGFloat> {
        Binding { CGFloat(options.lasso.lineThreshold) } set: { options.lasso.lineThreshold = Int($0.rounded()) }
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
                if options.mode == .lasso {
                    slider("Close Gaps", value: gap, range: 0...64, text: "\(options.lasso.gap)")
                    labelsButton
                    Button("More Fill Options", systemImage: "slider.horizontal.3") { showingMore.toggle() }
                        .labelStyle(.iconOnly)
                        .popover(isPresented: $showingMore) {
                            Form {
                                Toggle("Expand Under Line Art Automatically", isOn: autoExpand)
                                SliderRow(title: "Expand", value: expand, range: 0...64,
                                          text: "\(options.lasso.reach) px")
                                    .disabled(options.lasso.expand == nil)
                                SliderRow(title: "Line Art", value: lineThreshold, range: 0...99,
                                          text: "\(options.lasso.lineThreshold)%")
                                Toggle("Fill Narrow Areas", isOn: $options.lasso.fillsNarrowAreas)
                                Toggle("Anti-aliasing", isOn: $options.lasso.antialias)
                            }
                            .frame(width: 380, height: 320)
                            .presentationCompactAdaptation(.popover)
                        }
                } else if options.mode != .selection {
                    slider("Threshold", value: threshold, range: 1...100, text: "\(options.region.threshold)")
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
                    if options.reference == .labeled { labelsButton }
                    Button("More Fill Options", systemImage: "slider.horizontal.3") { showingMore.toggle() }
                        .labelStyle(.iconOnly)
                        .popover(isPresented: $showingMore) {
                            Form {
                                SliderRow(title: "Spread", value: spread, range: 0...100,
                                          text: "\(options.region.spread)%")
                                if options.mode == .contiguous {
                                    SliderRow(title: "Close Gap", value: closeGap, range: 0...32,
                                              text: "\(options.region.gap) px")
                                    Picker("Fill Extent", selection: $options.untilBoundaryColor) {
                                        Text("Similar Pixels").tag(false)
                                        Text("Until Boundary Color").tag(true)
                                    }
                                    if options.untilBoundaryColor {
                                        ColorPicker("Boundary Color", selection: boundaryColor, supportsOpacity: false)
                                    }
                                }
                                Toggle("Use Selection as Boundary", isOn: $options.useSelectionAsBoundary)
                                Section("Adjustments") {
                                    SliderRow(title: "Grow", value: grow, range: -40...40,
                                              text: "\(options.region.grow) px")
                                    Toggle("Stop Growing at Darkest Pixels", isOn: $options.region.stopsAtDarkest)
                                        .disabled(options.region.grow <= 0)
                                    SliderRow(title: "Feather", value: feather, range: 0...40,
                                              text: "\(options.region.feather) px")
                                    Toggle("Anti-aliasing", isOn: $options.region.antialias)
                                        .disabled(options.region.feather > 0)
                                }
                            }
                            .frame(width: 380, height: 420)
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

    private func slider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>,
                        text: String) -> some View {
        HStack {
            Text(title)
            TrackSlider(value: value, range: range, label: title, valueText: text)
                .frame(width: 140)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
        }
        .fixedSize()
    }

    /// button that opens the label picker
    private var labelsButton: some View {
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
}
