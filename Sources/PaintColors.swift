import CoreGraphics

/// the foreground and background paint colours
struct PaintColors: Codable, Equatable {
    /// extended sRGB components
    struct RGB: Codable, Equatable {
        var red: Double
        var green: Double
        var blue: Double

        var cgColor: CGColor {
            CGColor(colorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB)!,
                    components: [red, green, blue, 1])!
        }
    }

    var foreground = RGB(red: 0, green: 0, blue: 0)
    var background = RGB(red: 1, green: 1, blue: 1)
}
