import BrushKit
import Charts
import SwiftUI

/// a brush's settings, opened by swiping its row in the picker; read-only for now
struct BrushDetail: View {
    let brush: Brush
    let done: () -> Void

    private static let percent = FloatingPointFormatStyle<CGFloat>.Percent().precision(.fractionLength(0))
    private static let decimal = FloatingPointFormatStyle<CGFloat>().precision(.fractionLength(0...2))
    private static let degrees = Measurement<UnitAngle>.FormatStyle(
        width: .narrow, numberFormatStyle: FloatingPointFormatStyle<Double>().precision(.fractionLength(0)))

    var body: some View {
        NavigationStack {
            Form {
                if let thumbnail = brush.source.flatMap({ UIImage(data: $0.thumbnail) }) {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 160)
                        .accessibilityLabel("Preset Thumbnail")
                        .listRowBackground(Color.clear)
                }
                Section("Tip") {
                    LabeledContent("Size", value: "\(Int(brush.diameter.rounded())) px")
                    LabeledContent("Opacity", value: brush.opacity.formatted(Self.percent))
                    switch brush.spacing {
                    case .relative(let share):
                        LabeledContent("Spacing", value: share.formatted(Self.percent))
                    case .auto(let coefficient):
                        LabeledContent("Spacing", value: "Auto \(coefficient.formatted(Self.decimal))")
                    }
                    switch brush.tip {
                    case .auto(let tip):
                        LabeledContent("Shape", value: tip.shape == .rectangle ? "Rectangle" : "Ellipse")
                        LabeledContent("Ratio", value: tip.ratio.formatted(Self.decimal))
                    case .image(let tip):
                        LabeledContent("Picture", value: "\(tip.width) × \(tip.height) px")
                    }
                    LabeledContent("Angle", value: Measurement(value: Double(brush.tip.angle), unit: UnitAngle.radians)
                        .converted(to: .degrees).formatted(Self.degrees))
                    LabeledContent("Rotation", value: brush.rotation.map { rotation in
                        rotation.sensors.isEmpty ? "Fixed" : rotation.sensors.map {
                            switch $0.sensor {
                            case .pressure: "Pressure"
                            case .tiltDirection: "Tilt Direction"
                            case .drawingAngle(let settings):
                                (["Drawing Angle"]
                                    + (settings.offset == 0 ? [] : ["\(settings.offset.formatted())° offset"])
                                    + (settings.locked ? ["locked"] : [])
                                    + (settings.fanStep.map { step in
                                        ["fans every \(Measurement(value: Double(step), unit: UnitAngle.radians).converted(to: .degrees).formatted(Self.degrees))"]
                                    } ?? [])).joined(separator: ", ")
                            }
                        }.joined(separator: ", ")
                    } ?? "Off")
                    LabeledContent("Scatter", value: brush.scatter.map { scatter in
                        let amount = scatter.strength.formatted(Self.percent)
                        return switch brush.scatterAxes {
                        case .x: "\(amount) along stroke"
                        case .y: "\(amount) across stroke"
                        default: amount
                        }
                    } ?? "Off")
                    LabeledContent("Texture", value: brush.texture.map { texture in
                        ([texture.name, texture.grain.mode == .multiply ? "Multiply" : "Subtract"]
                            + (texture.scale == 1 ? [] : ["\(texture.scale.formatted(Self.percent)) scale"])
                            + (texture.strength?.sensors.contains { $0.sensor == .pressure } == true ? ["Pressure"] : []))
                            .joined(separator: ", ")
                    } ?? "Off")
                    if case .auto(let tip) = brush.tip {
                        LabeledContent("Density", value: tip.density.formatted(Self.percent))
                        let fade = tip.horizontalFade == tip.verticalFade
                            ? tip.horizontalFade.formatted(Self.percent)
                            : "\(tip.horizontalFade.formatted(Self.percent)) / \(tip.verticalFade.formatted(Self.percent))"
                        switch tip.falloff {
                        case .plain:
                            LabeledContent("Falloff", value: "Default")
                            LabeledContent("Fade", value: fade)
                        case .gauss:
                            LabeledContent("Falloff", value: "Gauss")
                            LabeledContent("Fade", value: fade)
                        case .curve:
                            LabeledContent("Falloff", value: "Soft")
                        }
                        LabeledContent("Antialiasing", value: tip.antialiased ? "On" : "Off")
                    }
                }
                Section("Pressure") {
                    CurveGraph(title: "Size", option: brush.size)
                    CurveGraph(title: "Opacity", option: brush.dabOpacity)
                    CurveGraph(title: "Flow", option: brush.flow)
                }
                if let source = brush.source {
                    Section("Source") {
                        LabeledContent("Pack", value: source.pack)
                        LabeledContent("Engine", value: source.engine)
                    }
                    if !source.unsupported.isEmpty {
                        Section {
                            ForEach(source.unsupported, id: \.self) { Text($0) }
                        } header: {
                            Text("Not Painted Yet (WIP)")
                        }
                    }
                }
            }
            .navigationTitle(brush.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done)
                }
            }
        }
    }
}

/// an option's value by pressure, both axes 0…1; flat when the option ignores pressure
private struct CurveGraph: View {
    let title: String
    let option: DabOption

    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
            Chart {
                LinePlot(x: "Pressure", y: title) { pressure in
                    Double(option.scale(for: DabInput(pressure: pressure)))
                }
            }
            .chartXScale(domain: 0...1)
            .chartYScale(domain: 0...1)
            .frame(height: 100)
            .accessibilityLabel("\(title) pressure curve")
        }
        .padding(.vertical, 4)
    }
}
