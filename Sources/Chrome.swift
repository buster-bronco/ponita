import SwiftUI
import UIKit

/// ponita's own solid chrome: colours and controls that don't react like glass
enum Chrome {
    static let fill = Color(uiColor: .secondarySystemBackground)
    static let line = Color(uiColor: .separator)
    static let ink = Color(uiColor: .label)
    static let target: CGFloat = 44
    /// one line of the bottom bar
    static let bottomBar: CGFloat = 56
}

/// icon or title button; a press dims it
struct ChromeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.hoverEffect, Capsule())
            .hoverEffect(.highlight)
            .frame(minWidth: Chrome.target, minHeight: Chrome.target)
            .contentShape(Rectangle())
            .foregroundStyle(.primary)
            .opacity(isEnabled ? (configuration.isPressed ? 0.4 : 1) : 0.3)
    }
}

extension ButtonStyle where Self == ChromeButtonStyle {
    static var chrome: ChromeButtonStyle { ChromeButtonStyle() }
}

/// a button that stays on: outline icon when off, an inverted filled pill when on
struct ChromeToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .symbolVariant(configuration.isOn ? .fill : .none)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(configuration.isOn ? Color(uiColor: .systemBackground) : .primary)
                .background(configuration.isOn ? Chrome.ink : .clear, in: Capsule())
                // same shape as the on pill
                .contentShape(.hoverEffect, Capsule())
                .hoverEffect(.highlight)
                .frame(minWidth: Chrome.target, minHeight: Chrome.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressDim())
        .opacity(isEnabled ? 1 : 0.3)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }

    private struct PressDim: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

extension ToggleStyle where Self == ChromeToggleStyle {
    static var chrome: ChromeToggleStyle { ChromeToggleStyle() }
}

/// a plain capsule switch, laid out like a form row
struct ChromeSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer()
                Capsule()
                    .fill(configuration.isOn ? Chrome.ink : Chrome.line)
                    .frame(width: 44, height: 26)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(Color(uiColor: .systemBackground))
                            .padding(3)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

extension ToggleStyle where Self == ChromeSwitchStyle {
    static var chromeSwitch: ChromeSwitchStyle { ChromeSwitchStyle() }
}

/// one-of-several picker drawn as a row of segments
struct ChromeSegmented<Value: Hashable, Segment: View>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    @ViewBuilder let segment: (Value) -> Segment
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button { selection = option } label: {
                    segment(option)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .foregroundStyle(isOn ? Color(uiColor: .systemBackground) : .primary)
                        .background(isOn ? Chrome.ink : .clear, in: Capsule())
                        .contentShape(Capsule())
                        .hoverEffect(.highlight)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Chrome.line.opacity(0.5), in: Capsule())
        .frame(minHeight: Chrome.target)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { segment($0).tag($0) }
            }
        }
    }
}

/// full-width solid bar: leading group, then trailing group pinned to the end, hairline under it;
/// the trailing group takes a second row when narrow
struct TopBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                // titles truncate before the row wraps
                HStack(spacing: 0) { leading }
                    .frame(minWidth: 0, idealWidth: 280, maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 8)
                HStack(spacing: 0) { trailing }
                    .fixedSize()
            }
            VStack(spacing: 0) {
                HStack(spacing: 0) { leading }
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 0) { trailing }
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .buttonStyle(.chrome)
        .toggleStyle(.chrome)
        .labelStyle(.iconOnly)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(minHeight: 50)
        .background(Chrome.fill)
        .overlay(alignment: .bottom) {
            Chrome.line.frame(height: 1 / displayScale)
        }
    }
}

/// full-width solid bar: leading group, centred middle, trailing group, hairline over it;
/// the middle takes its own row in compact width
struct BottomBar<Leading: View, Middle: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let middle: Middle
    @ViewBuilder let trailing: Trailing
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if sizeClass == .compact {
                VStack(spacing: 4) {
                    middle
                    HStack(spacing: 8) {
                        HStack(spacing: 0) { leading }
                            .fixedSize()
                        Spacer(minLength: 0)
                        HStack(spacing: 0) { trailing }
                            .fixedSize()
                    }
                }
            } else {
                HStack(spacing: 8) {
                    HStack(spacing: 0) { leading }
                        .fixedSize()
                    middle
                        .frame(maxWidth: .infinity)
                    HStack(spacing: 0) { trailing }
                        .fixedSize()
                }
            }
        }
        .buttonStyle(.chrome)
        .toggleStyle(.chrome)
        .tint(.primary)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(minHeight: Chrome.bottomBar)
        .background(Chrome.fill)
        .overlay(alignment: .top) {
            Chrome.line.frame(height: 1 / displayScale)
        }
    }
}

/// a short message floating over the bottom bar
struct BarNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Chrome.fill, in: Capsule())
            .overlay { Capsule().strokeBorder(Chrome.line) }
    }
}

/// an open window: its button's bounds, the side it opens toward, and how to close it
private struct PanelItem: Identifiable {
    let id: UUID
    let anchor: Anchor<CGRect>
    let opens: VerticalEdge
    let window: AnyView
    let close: () -> Void
}

private struct PanelKey: PreferenceKey {
    static var defaultValue: [PanelItem] { [] }

    static func reduce(value: inout [PanelItem], nextValue: () -> [PanelItem]) {
        value += nextValue()
    }
}

private struct PanelModifier<Window: View>: ViewModifier {
    @Binding var isPresented: Bool
    let opens: VerticalEdge
    let window: () -> Window
    @State private var id = UUID()

    func body(content: Content) -> some View {
        let presented = $isPresented
        return content.anchorPreference(key: PanelKey.self, value: .bounds) { anchor in
            guard presented.wrappedValue else { return [] }
            return [PanelItem(id: id, anchor: anchor, opens: opens, window: AnyView(window()),
                              close: { presented.wrappedValue = false })]
        }
    }
}

/// places the window beside its button, kept on screen
private struct PanelPlacement: Layout {
    let anchor: CGRect
    let opens: VerticalEdge
    /// right-to-left: the anchor comes in screen space, placement runs mirrored
    let mirrored: Bool
    private static let gap: CGFloat = 12
    private static let margin: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let window = subviews.first else { return }
        var button = anchor.offsetBy(dx: bounds.minX, dy: bounds.minY)
        if mirrored { button.origin.x = bounds.minX + bounds.maxX - button.maxX }
        let room = opens == .top
            ? button.minY - bounds.minY - Self.gap - Self.margin
            : bounds.maxY - button.maxY - Self.gap - Self.margin
        let ideal = window.sizeThatFits(.unspecified)
        let size = window.sizeThatFits(ProposedViewSize(width: min(ideal.width, bounds.width - 2 * Self.margin),
                                                        height: min(ideal.height, room)))
        let x = min(max(button.midX - size.width / 2, bounds.minX + Self.margin),
                    bounds.maxX - Self.margin - size.width)
        let y = opens == .top ? button.minY - Self.gap - size.height : button.maxY + Self.gap
        window.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
    }
}

extension View {
    /// a solid window that opens from this view; a touch outside closes it
    func panel<Window: View>(isPresented: Binding<Bool>, opens: VerticalEdge = .bottom,
                             @ViewBuilder content: @escaping () -> Window) -> some View {
        modifier(PanelModifier(isPresented: isPresented, opens: opens, window: content))
    }

    /// draws the window opened by a `panel` under it, over everything else
    func panelHost() -> some View {
        modifier(PanelHost())
    }
}

private struct PanelHost: ViewModifier {
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(PanelKey.self) { items in
            GeometryReader { proxy in
                ZStack {
                    if let item = items.last {
                        Color.clear
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .gesture(DragGesture(minimumDistance: 0).onEnded { _ in item.close() })
                            .accessibilityHidden(true)
                        PanelPlacement(anchor: proxy[item.anchor], opens: item.opens,
                                       mirrored: layoutDirection == .rightToLeft) {
                            PanelWindow { item.window }
                                .accessibilityAction(.escape) { item.close() }
                        }
                        .id(item.id)
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: items.last?.id)
            }
        }
        .transformPreference(PanelKey.self) { $0 = [] }
    }
}

/// solid rounded surface with a hairline edge
private struct PanelWindow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .background(Chrome.fill)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Chrome.line)
            }
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
            .accessibilityAddTraits(.isModal)
    }
}
