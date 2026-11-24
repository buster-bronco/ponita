import SwiftUI
import KraKit

/// settings for a fill layer's generator, written straight into the layer so the canvas previews them
struct GeneratorEditor: View {
    /// .kra generator names and titles, in Krita's menu order; only `color` is editable so far
    static let generators = [
        ("color", "Color"), ("gradient", "Gradient"), ("pattern", "Pattern"),
        ("screentone", "Screentone"), ("simplex_noise", "Simplex Noise"),
        ("multigrid", "Multigrid"), ("seexpr", "SeExpr"),
    ]

    @Binding var generator: Layer.Generator
    let title: String
    let cancel: () -> Void
    let done: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Generator", selection: name) {
                        // a generator from the file that isn't listed still shows
                        ForEach(Self.generators.contains { $0.0 == generator.name }
                                ? Self.generators : Self.generators + [(generator.name, generator.name)],
                                id: \.0) { id, title in
                            Text(id == "color" ? title : "\(title) (WIP)")
                                .tag(id)
                                .selectionDisabled(id != "color")
                        }
                    }
                }
                switch generator.name {
                case "color":
                    Section {
                        ColorPicker("Color", selection: color, supportsOpacity: false)
                    } footer: {
                        Text("Use the layer's opacity for transparency.")
                    }
                default:
                    Section {
                        Label("Editing this generator is WIP.", systemImage: "hammer")
                            .foregroundStyle(.secondary)
                        ForEach(generator.params.sorted { $0.key < $1.key }, id: \.key) { key, value in
                            LabeledContent(key) {
                                Text(value).lineLimit(2)
                            }
                        }
                    } header: {
                        Text("Settings")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done)
                }
            }
        }
        // swiping away would leave it unclear whether the live edits stay
        .interactiveDismissDisabled()
    }

    /// switching generators starts from that generator's defaults
    private var name: Binding<String> {
        Binding {
            generator.name
        } set: { name in
            guard name != generator.name, name == "color" else { return }
            generator = .color(CGColor(gray: 1, alpha: 1))
        }
    }

    private var color: Binding<CGColor> {
        Binding {
            generator.color ?? CGColor(gray: 1, alpha: 1)
        } set: {
            generator.color = $0
        }
    }
}
