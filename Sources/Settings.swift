import SwiftUI
import UIKit

enum Appearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

struct SettingsPanel: View {
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Appearance").font(.headline)
            ChromeSegmented(title: "Appearance", selection: $appearance, options: Appearance.allCases) {
                Text($0.title)
            }
        }
        .padding()
    }
}

/// sets the hosting window's interface style
struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> StyleProbe { StyleProbe() }

    func updateUIView(_ view: StyleProbe, context: Context) {
        view.style = style
    }

    final class StyleProbe: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { window?.overrideUserInterfaceStyle = style }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}
