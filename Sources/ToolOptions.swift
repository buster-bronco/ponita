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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { picker; buttons }.labelStyle(.titleAndIcon)
            HStack(spacing: 16) { picker; buttons }.labelStyle(.iconOnly)
            VStack(spacing: 0) {
                picker
                HStack(spacing: 16) { buttons }
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.chrome)
    }

    private var picker: some View {
        ChromeSegmented(title: "Lasso Mode", selection: $mode, options: [.add, .subtract]) { mode in
            Text(mode == .add ? "Add" : "Subtract")
        }
        .fixedSize()
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Deselect", systemImage: "xmark.circle", action: deselect)
            .disabled(!hasSelection)
        Group {
            Button("Cut to New Layer", systemImage: "scissors", action: cut)
            Button("Transform", systemImage: "arrow.up.left.and.arrow.down.right", action: transform)
        }
        .disabled(!hasSelection || !canLift)
    }
}

/// edge column of tall size and opacity sliders around the eraser, with the value beside the one in use
struct BrushSidebar: View {
    @Binding var brush: Brush
    @Binding var erasing: Bool
    /// the layout edge it sits on
    let edge: HorizontalEdge
    @State private var editing: Field?

    private enum Field { case size, opacity }

    var body: some View {
        // an erase preset erases regardless, so the toggle stays on
        let presetErases = brush.compositeOp == "erase"
        VStack(spacing: 4) {
            slider(.size, value: BrushControls.logDiameter($brush), range: BrushControls.logSizeRange,
                   label: "Size", text: BrushControls.sizeText(brush))
            Toggle("Eraser", systemImage: "eraser",
                   isOn: Binding(get: { presetErases || erasing }, set: { erasing = $0 }))
                .toggleStyle(.chrome)
                .labelStyle(.iconOnly)
                .disabled(presetErases)
            slider(.opacity, value: $brush.opacity, range: 0...1,
                   label: "Opacity", text: BrushControls.opacityText(brush))
        }
        .tint(.primary)
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .background(Chrome.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Chrome.line) }
    }

    private func slider(_ field: Field, value: Binding<CGFloat>, range: ClosedRange<CGFloat>,
                        label: String, text: String) -> some View {
        TrackSlider(value: value, range: range, label: label, valueText: text, axis: .vertical) {
            editing = $0 ? field : nil
        }
        .frame(width: Chrome.target)
        .frame(minHeight: 80, maxHeight: 180)
        .overlay(alignment: edge == .leading ? .leading : .trailing) {
            if editing == field {
                Text(text)
                    .monospacedDigit()
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Chrome.fill, in: Capsule())
                    .overlay { Capsule().strokeBorder(Chrome.line) }
                    // beside the column, clear of the finger
                    .offset(x: edge == .leading ? Chrome.target + 16 : -(Chrome.target + 16))
                    .accessibilityHidden(true)
            }
        }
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { toggles; actions }
            VStack(spacing: 0) {
                HStack(spacing: 16) { toggles }
                HStack(spacing: 16) { actions }
            }
        }
        .buttonStyle(.chrome)
    }

    private var toggles: some View {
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
        .toggleStyle(.chrome)
        .labelStyle(.iconOnly)
    }

    @ViewBuilder
    private var actions: some View {
        Button("Cancel", role: .cancel, action: cancel)
        Button("Apply", systemImage: "checkmark", action: apply)
            .labelStyle(.titleAndIcon)
            .fontWeight(.semibold)
    }
}

/// the fill tool's options; the mode picker takes its own row when narrow
struct FillBar: View {
    @Binding var options: FillOptions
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                modePicker
                modeOptions
            }
            VStack(spacing: 0) {
                modePicker
                HStack(spacing: 12) { modeOptions }
            }
        }
        .buttonStyle(.chrome)
    }

    private var modePicker: some View {
        ChromeSegmented(title: "Fill Mode", selection: $options.mode,
                        options: Array(FillMode.allCases)) { mode in
            Label(mode.title, systemImage: mode.icon)
        }
        .labelStyle(.iconOnly)
        .fixedSize()
    }

    @ViewBuilder
    private var modeOptions: some View {
        if options.mode == .lasso {
            slider("Close Gaps", value: gap, range: 0...64, text: "\(options.lasso.gap)")
            labelsButton
            Button("More Fill Options", systemImage: "slider.horizontal.3") { showingMore.toggle() }
                .labelStyle(.iconOnly)
                .panel(isPresented: $showingMore, opens: .top) {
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
                    .toggleStyle(.chromeSwitch)
                    .frame(minWidth: 280, idealWidth: 380, maxWidth: 380, minHeight: 200, idealHeight: 320, maxHeight: 320)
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
                .panel(isPresented: $showingMore, opens: .top) {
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
                    .toggleStyle(.chromeSwitch)
                    .frame(minWidth: 280, idealWidth: 380, maxWidth: 380, minHeight: 200, idealHeight: 420, maxHeight: 420)
                }
        }
    }

    private func slider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>,
                        text: String) -> some View {
        HStack {
            Text(title)
                .fixedSize()
            TrackSlider(value: value, range: range, label: title, valueText: text)
                .frame(minWidth: 60, idealWidth: 60, maxWidth: 140)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .trailing)
        }
        .fixedSize(horizontal: false, vertical: true)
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
        .panel(isPresented: $showingLabels, opens: .top) {
            ColorLabelPicker(labels: labels, isSelected: options.labels.contains) { label in
                if options.labels.remove(label) == nil { options.labels.insert(label) }
            }
            .frame(height: 30)
            .padding()
        }
    }
}

/// the gradient tool's row in the tool options bar
struct GradientBar: View {
    @Binding var options: GradientOptions
    @State private var showingMore = false

    var body: some View {
        HStack(spacing: 12) {
            menu("Shape", selection: $options.shape, icon: options.shape.icon, value: options.shape.title) {
                Label($0.title, systemImage: $0.icon)
            }
            menu("Repeat", selection: $options.repeats, icon: options.repeats.icon, value: options.repeats.title) {
                Label($0.title, systemImage: $0.icon)
            }
            Toggle("Reverse", systemImage: "arrow.left.arrow.right.square", isOn: $options.reverse)
                .toggleStyle(.chrome)
                .labelStyle(.iconOnly)
            Button("More Gradient Options", systemImage: "slider.horizontal.3") { showingMore.toggle() }
                .labelStyle(.iconOnly)
                .panel(isPresented: $showingMore, opens: .top) {
                    Form {
                        BlendModePicker(op: $options.blendMode)
                        Toggle("Dither", isOn: $options.dither)
                    }
                    .toggleStyle(.chromeSwitch)
                    .frame(minWidth: 280, idealWidth: 380, maxWidth: 380, minHeight: 160, idealHeight: 200, maxHeight: 200)
                }
        }
        .fixedSize()
        .buttonStyle(.chrome)
    }

    private func menu<Value: CaseIterable & Hashable, Row: View>(
        _ title: String, selection: Binding<Value>, icon: String, value: String,
        row: @escaping (Value) -> Row) -> some View where Value.AllCases: RandomAccessCollection {
        Menu {
            Picker(title, selection: selection) {
                ForEach(Array(Value.allCases), id: \.self) { row($0).tag($0) }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: icon)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .fixedSize()
    }
}
