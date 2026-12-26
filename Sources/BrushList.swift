import SwiftUI

/// brush preset picker, with size and opacity sliders for the selected preset and stroke smoothing
struct BrushList: View {
    @Binding var brushes: [Brush]
    @Binding var selection: Brush.ID
    /// 0…1, shared by every brush
    @Binding var smoothing: Double
    /// the brush whose sheet is open
    @State private var inspecting: Brush.ID?

    /// the longest slider title in the dropdown
    private static let smoothingTitle = "Smoothing"

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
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
                    .listRowBackground(isSelected ? Color(uiColor: .systemGray2) : Color.clear)
                    // full swipe opens the sheet straight away
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Edit Brush", systemImage: "slider.horizontal.3") { inspecting = brush.id }
                            // swipe buttons fill with the tint, and the list's primary tint is white in dark mode
                            .tint(.blue)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
            }
            .sheet(isPresented: Binding(get: { inspecting != nil }, set: { if !$0 { inspecting = nil } })) {
                if let brush = brushes.first(where: { $0.id == inspecting }) {
                    BrushDetail(brush: brush, done: { inspecting = nil })
                }
            }
            if let index = brushes.firstIndex(where: { $0.id == selection }) {
                Divider()
                VStack(spacing: 8) {
                    BrushControls(brush: $brushes[index], widestTitle: Self.smoothingTitle)
                    SliderRow(title: Self.smoothingTitle, value: Binding { CGFloat(smoothing) } set: { smoothing = Double($0) },
                              range: 0...1,
                              text: smoothing > 0 ? smoothing.formatted(.percent.precision(.fractionLength(0))) : "Off",
                              widestTitle: Self.smoothingTitle)
                }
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
    /// longest title among the rows these line up with
    var widestTitle: String?

    static let sizeRange: ClosedRange<CGFloat> = 1...1000

    /// log of the diameter, so small sizes get as much travel as big ones (like Krita's slider)
    static func logDiameter(_ brush: Binding<Brush>) -> Binding<CGFloat> {
        Binding {
            log(brush.wrappedValue.diameter)
        } set: {
            brush.wrappedValue.diameter = min(max(exp($0).rounded(), sizeRange.lowerBound), sizeRange.upperBound)
        }
    }

    static let logSizeRange = log(sizeRange.lowerBound)...log(sizeRange.upperBound)

    static func sizeText(_ brush: Brush) -> String { "\(Int(brush.diameter.rounded())) px" }

    static func opacityText(_ brush: Brush) -> String {
        Double(brush.opacity).formatted(.percent.precision(.fractionLength(0)))
    }

    var body: some View {
        VStack(spacing: 8) {
            SliderRow(title: "Size", value: Self.logDiameter($brush), range: Self.logSizeRange,
                      text: Self.sizeText(brush), widestTitle: widestTitle)
            SliderRow(title: "Opacity", value: $brush.opacity, range: 0...1,
                      text: Self.opacityText(brush), widestTitle: widestTitle)
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let text: String
    /// longest title among the rows this one lines up with
    var widestTitle: String?
    /// true when a drag starts, false when it ends
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        HStack {
            if let widestTitle {
                // title column as wide as the longest title
                Text(widestTitle)
                    .fixedSize()
                    .hidden()
                    .overlay(alignment: .leading) { Text(title) }
            } else {
                Text(title)
                    .frame(width: 64, alignment: .leading)
            }
            TrackSlider(value: $value, range: range, label: title, valueText: text,
                        onEditingChanged: onEditingChanged)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }
}
