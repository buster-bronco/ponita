import SwiftUI
import KraKit

/// settings for a new canvas; `create` gets them with the file name once they're all usable
struct NewCanvasSheet: View {
    private struct Size: Hashable {
        let name: String
        let width: Int
        let height: Int
        /// pixels per inch
        let resolution: Int
    }

    private enum Background {
        case white, transparent, color
    }

    private static let sizes: [Size] = {
        let screen = UIScreen.main.nativeBounds.size
        return [
            Size(name: "Screen", width: Int(max(screen.width, screen.height)),
                 height: Int(min(screen.width, screen.height)), resolution: 264),
            Size(name: "A4", width: 2480, height: 3508, resolution: 300),
            Size(name: "Letter", width: 2550, height: 3300, resolution: 300),
            Size(name: "Square", width: 2048, height: 2048, resolution: 300),
            Size(name: "HD", width: 1920, height: 1080, resolution: 72),
            Size(name: "4K", width: 3840, height: 2160, resolution: 72),
        ]
    }()
    /// Krita's default image size
    private static let initial = sizes[1]
    private static let maxSide = 16384
    /// share of the device's memory one layer may take, leaving room for more layers, the composite and undo
    private static let memoryShare = 8

    let create: (KraBlank, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = Library.uniqueURL(for: "Untitled.kra").deletingPathExtension().lastPathComponent
    @State private var width = String(initial.width)
    @State private var height = String(initial.height)
    @State private var resolution = String(initial.resolution)
    @State private var background = Background.white
    @State private var color = Color.white
    @State private var format = PixelFormat.paintable[0]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $name)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                    }
                } footer: {
                    if let nameProblem {
                        Text(nameProblem).foregroundStyle(.red)
                    }
                }
                Section {
                    Picker("Size", selection: size) {
                        ForEach(Self.sizes, id: \.self) { size in
                            Text(verbatim: "\(size.name) (\(size.width) × \(size.height))").tag(Size?.some(size))
                        }
                        Divider()
                        Text("Custom").tag(Size?.none).selectionDisabled()
                    }
                    LabeledContent("Width") {
                        HStack(spacing: 16) {
                            Button("Swap Width and Height", systemImage: "arrow.left.arrow.right") {
                                (width, height) = (height, width)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .tint(.primary)
                            NumberField(label: "Width", text: $width, unit: "px")
                        }
                    }
                    LabeledContent("Height") {
                        NumberField(label: "Height", text: $height, unit: "px")
                    }
                    LabeledContent("Resolution") {
                        NumberField(label: "Resolution", text: $resolution, unit: "ppi")
                    }
                } footer: {
                    if let sizeProblem {
                        Text(sizeProblem).foregroundStyle(.red)
                    } else if let blank {
                        let cm = { (pixels: Int) in
                            (Double(pixels) / Double(blank.resolution) * 2.54).formatted(.number.precision(.fractionLength(1)))
                        }
                        let megabytes = max(1, blank.width * blank.height * format.pixelSize / 1_048_576)
                        Text(verbatim: "\(blank.width) × \(blank.height) px · \(cm(blank.width)) × \(cm(blank.height)) cm · about \(megabytes) MB per layer")
                    }
                }
                Section {
                    Picker("Background", selection: $background) {
                        Text("White").tag(Background.white)
                        Text("Transparent").tag(Background.transparent)
                        Text("Color").tag(Background.color)
                    }
                    .pickerStyle(.segmented)
                    if background == .color {
                        ColorPicker("Background Color", selection: $color, supportsOpacity: false)
                    }
                }
                Section {
                    DisclosureGroup {
                        Picker("Model", selection: model) {
                            Text("RGB").tag(PixelFormat.Model.rgb)
                            Text("Grayscale").tag(PixelFormat.Model.gray)
                        }
                        .pickerStyle(.segmented)
                        Picker("Depth", selection: $format) {
                            ForEach(PixelFormat.paintable.filter { $0.model == format.model }, id: \.self) {
                                Text(depth(of: $0)).tag($0)
                            }
                        }
                        .pickerStyle(.segmented)
                        LabeledContent("Profile", value: (format.model == .rgb ? "sRGB" : "Gray")
                                       + (format.bitsPerComponent > 8 ? " (linear)" : ""))
                    } label: {
                        LabeledContent("Color", value: (format.model == .rgb ? "RGB" : "Grayscale")
                                       + " · \(depth(of: format))")
                    }
                    .tint(.secondary)
                }
            }
            .navigationTitle("New Canvas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(.primary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        guard let blank else { return }
                        create(blank, name.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    }
                    .disabled(nameProblem != nil || sizeProblem != nil)
                }
            }
        }
    }

    /// the built-in size the fields spell out, nil for a custom size
    private var size: Binding<Size?> {
        Binding {
            Self.sizes.first {
                String($0.width) == width && String($0.height) == height && String($0.resolution) == resolution
            }
        } set: { size in
            guard let size else { return }
            width = String(size.width)
            height = String(size.height)
            resolution = String(size.resolution)
        }
    }

    /// a change of model keeps the depth
    private var model: Binding<PixelFormat.Model> {
        Binding {
            format.model
        } set: { model in
            format = PixelFormat.paintable.first {
                $0.model == model && $0.bitsPerComponent == format.bitsPerComponent && $0.isFloat == format.isFloat
            } ?? format
        }
    }

    private func depth(of format: PixelFormat) -> String {
        "\(format.bitsPerComponent)-bit" + (format.isFloat ? " float" : "")
    }

    /// nil while a number is missing or zero
    private var blank: KraBlank? {
        guard let width = Int(width), let height = Int(height), let resolution = Int(resolution),
              width > 0, height > 0, resolution > 0 else { return nil }
        let fill: CGColor? = switch background {
        case .white: CGColor(gray: 1, alpha: 1)
        case .transparent: nil
        case .color: UIColor(color).cgColor
        }
        return KraBlank(width: width, height: height, format: format, resolution: resolution, background: fill)
    }

    private var nameProblem: String? {
        switch Library.problem(with: name) {
        case .empty: "Give the canvas a name."
        case .illegal: "A name can’t contain “/” or “:” or start with a period."
        case .taken: "A canvas named “\(name.trimmingCharacters(in: .whitespaces))” already exists."
        case nil: nil
        }
    }

    private var sizeProblem: String? {
        guard let blank else { return "Width, height and resolution must be at least 1." }
        let layerBytes = UInt64(blank.width * blank.height * format.pixelSize)
        if max(blank.width, blank.height) > Self.maxSide
            || layerBytes > ProcessInfo.processInfo.physicalMemory / UInt64(Self.memoryShare) {
            return "Too large to paint on this iPad. Reduce the size or depth."
        }
        return nil
    }
}

/// digits typed into a short field, with the unit beside it
private struct NumberField: View {
    let label: String
    @Binding var text: String
    let unit: String

    var body: some View {
        HStack {
            TextField(label, text: $text)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 96)
                // six digits is past any size the sheet accepts
                .onChange(of: text) { text = String(text.filter { $0.isASCII && $0.isNumber }.prefix(6)) }
            Text(unit)
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .leading)
        }
    }
}
