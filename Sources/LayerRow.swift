import SwiftUI
import KraKit

/// a layer's always-visible row: visibility, name, opacity and toggles
struct LayerHeader: View {
    @Binding var layer: Layer
    let isSelected: Bool
    /// groups only: whether children are showing
    let isOpen: Binding<Bool>?
    /// the document has an animated layer, so every row keeps a column for the marker
    let showsAnimation: Bool

    var body: some View {
        HStack(spacing: 4) {
            ToggleIcon(isOn: $layer.visible, on: "eye", off: "eye.slash", label: "Visible")
            if showsAnimation {
                Group {
                    if layer.isAnimated {
                        Image(systemName: "film.stack")
                            .fontWeight(.regular)
                            .accessibilityLabel("Animated")
                    } else {
                        Color.clear
                    }
                }
                .frame(width: ToggleIcon.size, height: ToggleIcon.size)
            }
            Label(layer.name, systemImage: layer.kind.symbol)
                .lineLimit(1)
            Spacer()
            Text(
                layer.opacityFraction,
                format: .percent.precision(.fractionLength(0))
            )
            // secondary gray is too faint on the selection gray
            .foregroundStyle(isSelected ? .primary : .secondary)
            ToggleIcon(isOn: $layer.locked, on: "lock.fill", off: "lock.open", label: "Locked")
            ToggleIcon(isOn: $layer.inheritsAlpha, on: "square.on.square.intersection.dashed",
                       label: "Inherit Alpha")
            if layer.kind == .paint {
                ToggleIcon(isOn: $layer.alphaLocked, on: "checkerboard.rectangle",
                           label: "Alpha Lock")
            } else {
                // keeps columns lined up across rows
                Color.clear.frame(width: ToggleIcon.size, height: ToggleIcon.size)
            }
            if let isOpen {
                DisclosureChevron(isOpen: isOpen)
            }
        }
        .foregroundStyle(.primary)
        .fontWeight(isSelected ? .bold : nil)
    }
}

/// everything behind a row: blurred backdrop, scrim, selection card and label bar
struct LayerRowBackground: View {
    let label: Layer.ColorLabel
    let backdrop: CGImage?
    /// document size, for the backdrop's aspect ratio
    let aspect: CGSize
    /// group-depth indent for card and bar, matching the row content
    let inset: CGFloat
    let isSelected: Bool

    private static let cornerRadius: CGFloat = 12
    private let shape = RoundedRectangle(cornerRadius: cornerRadius)

    var body: some View {
        let card = EdgeInsets(top: 3, leading: inset + 4, bottom: 3, trailing: 4)
        ZStack {
            if let backdrop {
                // full-bleed, or held inside the selection card
                LayerBackdrop(image: backdrop, aspect: aspect)
                    .clipShape(.rect(cornerRadius: isSelected ? Self.cornerRadius : 0))
                    .padding(isSelected ? card : EdgeInsets())
                    .transition(.opacity)
            }
            // scrim keeps text legible over the backdrop
            Color(uiColor: .systemBackground).opacity(0.35)
            if isSelected {
                // neutral glass, colour comes from the label bar
                selection
                    .padding(card)
            }
            // part of the block background so it runs unbroken down an open panel
            LabelBar(label: label, isSelected: isSelected)
                .padding(.vertical, 8)
                // just inside the selection card's leading edge
                .padding(.leading, inset + 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    /// drawn glass: a real material re-blurs past the cell clip and leaves a line between
    /// header and panel. one shape spans both so the rim only shows on the outer edge
    private var selection: some View {
        shape
            .fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.08)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                // specular rim, brightest along the top edge as if lit from above
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.12)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
    }
}

/// only place the colour label shows; unlabeled layers get a faint neutral bar
private struct LabelBar: View {
    let label: Layer.ColorLabel
    let isSelected: Bool

    var body: some View {
        // full-strength colour over any backdrop; selection shows as width and glow
        let color = label.color ?? Color.primary.opacity(isSelected ? 0.5 : 0.2)
        Capsule()
            .fill(color)
            .frame(width: isSelected ? 6 : 3)
            .shadow(color: isSelected ? (label.color ?? .clear).opacity(0.7) : .clear, radius: 4)
            .animation(.snappy, value: isSelected)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// shows or hides a group's children, like List's outline chevron
private struct DisclosureChevron: View {
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            Image(systemName: "chevron.right")
                .fontWeight(.semibold)
                .foregroundStyle(.tint)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: ToggleIcon.size, height: ToggleIcon.size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isOpen ? "Collapse" : "Expand")
    }
}

/// tappable layer-property icon, dimmed when off
private struct ToggleIcon: View {
    static let size: CGFloat = 28

    @Binding var isOn: Bool
    let on: String
    var off: String?
    let label: String

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Image(systemName: isOn ? on : (off ?? on))
                .fontWeight(.regular)
                .opacity(isOn ? 1 : 0.3)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Rectangle())
        }
        // borderless so only the icon reacts
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

extension Layer.Kind {
    var symbol: String {
        switch self {
        case .paint: "paintbrush"
        case .group: "folder"
        case .generator: "wand.and.stars"
        case .adjustment: "slider.horizontal.3"
        case .clone: "square.on.square"
        case .file: "doc"
        case .shape: "skew"
        }
    }
}
