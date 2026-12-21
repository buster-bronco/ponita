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

/// full-width solid bar: leading group, then trailing group pinned to the end, hairline under it
struct TopBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) { leading }
            Spacer(minLength: 8)
            HStack(spacing: 0) { trailing }
                .fixedSize()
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

/// full-width solid bar: leading group, centred middle, trailing group, hairline over it
struct BottomBar<Leading: View, Middle: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let middle: Middle
    @ViewBuilder let trailing: Trailing
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) { leading }
                .fixedSize()
            middle
                .frame(maxWidth: .infinity)
            HStack(spacing: 0) { trailing }
                .fixedSize()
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
