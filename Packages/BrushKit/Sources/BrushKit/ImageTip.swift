import Accelerate
import CoreGraphics
import Foundation

/// a brush tip painted from a picture, as a .kpp image brush stores it
public struct ImageTip: Sendable {
    /// the picture at one size
    struct Level: Sendable {
        let width: Int
        let height: Int
        /// 0…1, row by row
        let coverage: [Float]
    }

    /// pixels in the picture
    public let width: Int
    public let height: Int
    /// the picture, then copies each half the size of the one before
    let levels: [Level]
    /// radians the tip is turned about its centre
    public var angle: CGFloat

    /// `coverage` is 0…1 row by row; a count that differs from `width * height` gives an empty tip
    public init(width: Int, height: Int, coverage: [Float], angle: CGFloat = 0) {
        self.angle = angle
        guard width > 0, height > 0, coverage.count == width * height else {
            self.width = 0
            self.height = 0
            levels = []
            return
        }
        self.width = width
        self.height = height
        var levels = [Level(width: width, height: height, coverage: coverage)]
        while let last = levels.last, last.width > 1, last.height > 1 {
            let halfWidth = (last.width + 1) / 2, halfHeight = (last.height + 1) / 2
            var source = last.coverage
            var half = [Float](repeating: 0, count: halfWidth * halfHeight)
            source.withUnsafeMutableBytes { from in
                half.withUnsafeMutableBytes { to in
                    var whole = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(last.height),
                                              width: vImagePixelCount(last.width),
                                              rowBytes: last.width * MemoryLayout<Float>.stride)
                    var smaller = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(halfHeight),
                                                width: vImagePixelCount(halfWidth),
                                                rowBytes: halfWidth * MemoryLayout<Float>.stride)
                    _ = vImageScale_PlanarF(&whole, &smaller, nil, vImage_Flags(kvImageHighQualityResampling))
                }
            }
            levels.append(Level(width: halfWidth, height: halfHeight, coverage: vDSP.clip(half, to: 0...1)))
        }
        self.levels = levels
    }

    /// canvas pixels per picture pixel when the longer side is `diameter`
    func scale(diameter: CGFloat) -> CGFloat {
        diameter / CGFloat(max(width, height, 1))
    }

    /// the box around the turned picture when its longer side is `diameter`
    public func turnedSize(diameter: CGFloat) -> CGSize {
        let scale = scale(diameter: diameter)
        let wide = CGFloat(width) * scale, tall = CGFloat(height) * scale
        let across = abs(cos(angle)), down = abs(sin(angle))
        return CGSize(width: wide * across + tall * down, height: wide * down + tall * across)
    }
}

/// the two kinds of tip a .kpp stores
public enum Tip: Sendable {
    case auto(AutoTip)
    case image(ImageTip)

    /// radians the tip is turned about its centre
    public var angle: CGFloat {
        get {
            switch self {
            case .auto(let tip): tip.angle
            case .image(let tip): tip.angle
            }
        }
        set {
            switch self {
            case .auto(var tip):
                tip.angle = newValue
                self = .auto(tip)
            case .image(var tip):
                tip.angle = newValue
                self = .image(tip)
            }
        }
    }

    /// the box around the turned tip at a diameter
    public func turnedSize(diameter: CGFloat) -> CGSize {
        switch self {
        case .auto(let tip): tip.turnedSize(diameter: diameter)
        case .image(let tip): tip.turnedSize(diameter: diameter)
        }
    }

    /// the unturned tip's width or height at a diameter, whichever is less
    public func shorterSide(diameter: CGFloat) -> CGFloat {
        switch self {
        case .auto(let tip): min(diameter, diameter * tip.ratio)
        case .image(let tip): CGFloat(min(tip.width, tip.height)) * tip.scale(diameter: diameter)
        }
    }
}
