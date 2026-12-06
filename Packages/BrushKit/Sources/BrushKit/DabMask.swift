import CoreGraphics
import Foundation

/// a round brush tip, with the fields a .kpp mask generator stores
public struct RoundTip: Sendable, Equatable {
    public enum Falloff: Sendable, Equatable {
        /// solid core, then a fade out to the rim
        case plain
        /// a disc blurred by a Gaussian
        case gauss
        /// coverage read off a curve of squared distance from the centre, 0 at the centre and 1 at the rim
        case curve(Curve)
    }

    public var falloff: Falloff
    /// 0…1 along x; 1 is solid out to the rim
    public var horizontalFade: CGFloat
    /// 0…1 along y; 1 is solid out to the rim
    public var verticalFade: CGFloat
    /// fades the rim and averages several samples per pixel in small dabs
    public var antialiased: Bool

    public init(falloff: Falloff, horizontalFade: CGFloat, verticalFade: CGFloat, antialiased: Bool) {
        self.falloff = falloff
        self.horizontalFade = horizontalFade
        self.verticalFade = verticalFade
        self.antialiased = antialiased
    }
}

/// how much of each canvas pixel one dab covers
public struct DabMask: Sendable {
    /// canvas pixel at the mask's top-left corner
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    /// 0…1, row by row
    public let coverage: [Float]

    /// pixels of solid core a plain tip keeps at fade 0
    static let smallestCore = 1.0
    /// blur sigma of the softest gauss tip, in radii
    static let softestSigma = 6761.0 / 25000
    /// sigmas between a gauss tip's solid core and its rim
    static let rimSigmas = 2.5
    /// table entries per pixel of diameter for a curve tip
    static let curveSamplesPerPixel = 4.0
    /// pixels over which an antialiased rim fades out
    static let rimFade = 1.0
    /// antialiased dabs under this diameter average a grid of samples per pixel
    static let supersampledBelow: CGFloat = 10
    /// samples per pixel side in that grid
    static let supersampling = 3
    /// antialiased dabs under this diameter use the finer grid
    static let finelySupersampledBelow: CGFloat = 1
    /// samples per pixel side in the finer grid
    static let fineSupersampling = 6

    /// `center` is in canvas points and may fall between pixels
    public init(tip: RoundTip, diameter: CGFloat, center: CGPoint) {
        let radius = Double(diameter) / 2
        let centerX = Double(center.x), centerY = Double(center.y)
        guard radius > 0, radius.isFinite, centerX.isFinite, centerY.isFinite else {
            x = 0
            y = 0
            width = 0
            height = 0
            coverage = []
            return
        }
        let fadeX = min(max(Double(tip.horizontalFade), 0), 1)
        let fadeY = min(max(Double(tip.verticalFade), 0), 1)

        // coverage at an offset from the centre, in pixels
        let sample: (Double, Double) -> Double
        switch tip.falloff {
        case .plain:
            let coreX = fadeX > 0 ? fadeX * radius : Self.smallestCore
            let coreY = fadeY > 0 ? fadeY * radius : Self.smallestCore
            let inset = tip.antialiased ? Self.rimFade : 0
            sample = { dx, dy in
                let toRim = (dx * dx + dy * dy) / (radius * radius)
                guard toRim <= 1 else { return 0 }
                let coreDX = (abs(dx) + inset) / coreX, coreDY = (abs(dy) + inset) / coreY
                let toCore = coreDX * coreDX + coreDY * coreDY
                guard toCore > 1 else { return 1 }
                return 1 - toRim * (toCore - 1) / (toCore - toRim)
            }

        case .gauss:
            let sigma = Self.softestSigma * (1 - (fadeX + fadeY) / 2) * radius
            let core = radius - Self.rimSigmas * sigma
            let scale = 1 / (sigma * 2.0.squareRoot())
            let profile: (Double) -> Double = { distance in
                guard sigma > 0 else { return 1 }
                return (erf((distance + core) * scale) - erf((distance - core) * scale)) / (2 * erf(core * scale))
            }
            let fadeStart = max(radius - Self.rimFade, 0)
            let fadeStartCoverage = profile(fadeStart)
            sample = { dx, dy in
                let distance = (dx * dx + dy * dy).squareRoot()
                guard distance <= radius else { return 0 }
                if tip.antialiased, distance > fadeStart {
                    return fadeStartCoverage * (radius - distance) / (radius - fadeStart)
                }
                return profile(distance)
            }

        case .curve(let curve):
            let last = max((Double(diameter) * Self.curveSamplesPerPixel).rounded(), 1)
            let table = (0...Int(last)).map { Double(curve(CGFloat(Double($0) / last))) }
            let profile: (Double) -> Double = { toRim in
                let position = toRim * last
                let index = min(Int(position), table.count - 2)
                return table[index] + (table[index + 1] - table[index]) * (position - Double(index))
            }
            let fadeStartRadius = max(radius - Self.rimFade, 0) / radius
            let fadeStart = fadeStartRadius * fadeStartRadius
            let fadeStartCoverage = profile(fadeStart)
            sample = { dx, dy in
                let toRim = (dx * dx + dy * dy) / (radius * radius)
                guard toRim <= 1 else { return 0 }
                if tip.antialiased, toRim > fadeStart {
                    return fadeStartCoverage * (1 - toRim) / (1 - fadeStart)
                }
                return profile(toRim)
            }
        }

        let left = Int((centerX - radius).rounded(.down)), top = Int((centerY - radius).rounded(.down))
        let width = Int((centerX + radius).rounded(.up)) - left
        let height = Int((centerY + radius).rounded(.up)) - top
        let side = !tip.antialiased || diameter >= Self.supersampledBelow ? 1
            : diameter < Self.finelySupersampledBelow ? Self.fineSupersampling : Self.supersampling

        var coverage = [Float](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width {
                var sum = 0.0
                for subRow in 0..<side {
                    let dy = Double(top + row) + (Double(subRow) + 0.5) / Double(side) - centerY
                    for subColumn in 0..<side {
                        let dx = Double(left + column) + (Double(subColumn) + 0.5) / Double(side) - centerX
                        sum += sample(dx, dy)
                    }
                }
                coverage[row * width + column] = Float(sum / Double(side * side))
            }
        }
        x = left
        y = top
        self.width = width
        self.height = height
        self.coverage = coverage
    }
}
