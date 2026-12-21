import SwiftUI

@main
struct PonitaApp: App {
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some Scene {
        WindowGroup {
            ContentView()
                .background(WindowAppearance(style: appearance.style).allowsHitTesting(false))
        }
    }
}
