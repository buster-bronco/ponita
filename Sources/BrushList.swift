import SwiftUI

/// brush preset picker, with size and opacity sliders for the selected preset
struct BrushList: View {
    @Binding var brushes: [Brush]
    @Binding var selection: Brush.ID
    /// the brush whose sheet is open
    @State private var inspecting: Brush.ID?

    var body: some View {
        VStack(spacing: 0) {
            List(brushes) { brush in
                let isSelected = brush.id == selection
                HStack {
                    Label(brush.name, systemImage: brush.compositeOp == "erase" ? "eraser" : "paintbrush.pointed")
                        .lineLimit(1)
                    Spacer()
                    Text("\(Int(brush.diameter.rounded())) px")
                        // secondary gray is too faint on the selection gray
                        .foregroundStyle(isSelected ? .primary : .secondary)
                }
                .foregroundStyle(.primary)
                .fontWeight(isSelected ? .bold : nil)
                .contentShape(Rectangle())
                .onTapGesture { selection = brush.id }
                // same neutral highlight as the layer docker
                .listRowBackground(isSelected ? Color(uiColor: .systemGray2) : nil)
                // full swipe opens the sheet straight away
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button("Edit Brush", systemImage: "slider.horizontal.3") { inspecting = brush.id }
                        // swipe buttons fill with the tint, and the list's primary tint is white in dark mode
                        .tint(.blue)
                }
            }
            .sheet(isPresented: Binding(get: { inspecting != nil }, set: { if !$0 { inspecting = nil } })) {
                if let brush = brushes.first(where: { $0.id == inspecting }) {
                    BrushDetail(brush: brush, done: { inspecting = nil })
                }
            }
            if let index = brushes.firstIndex(where: { $0.id == selection }) {
                Divider()
                BrushControls(brush: $brushes[index])
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .tint(.primary)
    }
}

/// size and opacity of one brush
struct BrushControls: View {
    @Binding var brush: Brush

    static let sizeRange: ClosedRange<CGFloat> = 1...1000

    /// Log scale, so small sizes get as much travel as big ones (like Krita's slider).
    private var logDiameter: Binding<CGFloat> {
        Binding {
            log(brush.diameter)
        } set: {
            brush.diameter = min(max(exp($0).rounded(), Self.sizeRange.lowerBound),
                                 Self.sizeRange.upperBound)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            SliderRow(title: "Size", value: logDiameter,
                      range: log(Self.sizeRange.lowerBound)...log(Self.sizeRange.upperBound),
                      text: "\(Int(brush.diameter.rounded())) px")
            SliderRow(title: "Opacity", value: $brush.opacity, range: 0...1,
                      text: Double(brush.opacity).formatted(.percent.precision(.fractionLength(0))))
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let text: String
    /// true when a drag starts, false when it ends
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        HStack {
            Text(title)
                .frame(width: 64, alignment: .leading)
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
                .accessibilityLabel(title)
                .accessibilityValue(text)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }
}
