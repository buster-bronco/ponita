import CoreGraphics
import Foundation

/// a generated brush tip, with the fields a .kpp auto brush stores
public struct AutoTip: Sendable, Equatable {
    public enum Shape: Sendable, Equatable {
        case ellipse
        case rectangle
    }

    public enum Falloff: Sendable, Equatable {
        /// solid core, then a fade out to the rim
        case plain
        /// a disc blurred by a Gaussian
        case gauss
        /// coverage read off a curve of squared distance from the centre, 0 at the centre and 1 at the rim
        case curve(Curve)
    }

    /// rectangles are drawn for the plain falloff only
    public var shape: Shape
    public var falloff: Falloff
    /// 0…1 along x; 1 is solid out to the rim
    public var horizontalFade: CGFloat
    /// 0…1 along y; 1 is solid out to the rim
    public var verticalFade: CGFloat
    /// fades the rim and averages several samples per pixel in small dabs
    public var antialiased: Bool
    /// height over width
    public var ratio: CGFloat
    /// radians the tip is turned about its centre
    public var angle: CGFloat
    /// share of its covered pixels each dab keeps, 0…1
    public var density: CGFloat

    /// pixels of width or height below which a dab is skipped
    public static let smallestSide: CGFloat = 0.01

    public init(shape: Shape = .ellipse, falloff: Falloff, horizontalFade: CGFloat, verticalFade: CGFloat,
                antialiased: Bool, ratio: CGFloat = 1, angle: CGFloat = 0, density: CGFloat = 1) {
        self.shape = shape
        self.falloff = falloff
        self.horizontalFade = horizontalFade
        self.verticalFade = verticalFade
        self.antialiased = antialiased
        self.ratio = ratio
        self.angle = angle
        self.density = density
    }

    /// the box around the turned tip at a diameter
    public func turnedSize(diameter: CGFloat) -> CGSize {
        let height = diameter * ratio
        let across = abs(cos(angle)), down = abs(sin(angle))
        return CGSize(width: diameter * across + height * down, height: diameter * down + height * across)
    }
}

/// the SplitMix64 generator, so a seed always gives the same numbers
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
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
    public internal(set) var coverage: [Float]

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
    /// antialiased dabs narrower or shorter than this average a grid of samples per pixel
    static let supersampledBelow = 10.0
    /// samples per pixel side in that grid
    static let supersampling = 3
    /// antialiased dabs narrower or shorter than this use the finer grid
    static let finelySupersampledBelow = 1.0
    /// samples per pixel side in the finer grid
    static let fineSupersampling = 6

    /// `center` is in canvas points and may fall between pixels; `seed` picks the pixels density drops
    public init(tip: AutoTip, diameter: CGFloat, center: CGPoint, seed: UInt64) {
        let radius = Double(diameter) / 2, ratio = Double(tip.ratio)
        let radiusY = radius * ratio
        let centerX = Double(center.x), centerY = Double(center.y)
        let turned = tip.turnedSize(diameter: diameter)
        let reachX = Double(turned.width) / 2, reachY = Double(turned.height) / 2
        guard radius > 0, radiusY > 0, reachX.isFinite, reachY.isFinite, centerX.isFinite, centerY.isFinite else {
            x = 0
            y = 0
            width = 0
            height = 0
            coverage = []
            return
        }
        let fadeX = min(max(Double(tip.horizontalFade), 0), 1)
        let fadeY = min(max(Double(tip.verticalFade), 0), 1)

        // coverage at an offset from the centre, in pixels along the unturned tip's axes
        let sample: (Double, Double) -> Double
        switch tip.falloff {
        case .plain:
            let coreX = fadeX > 0 ? fadeX * radius : Self.smallestCore
            let coreY = fadeY > 0 ? fadeY * radiusY : Self.smallestCore
            let inset = tip.antialiased ? Self.rimFade : 0
            switch tip.shape {
            case .ellipse:
                sample = { dx, dy in
                    let rimDX = dx / radius, rimDY = dy / radiusY
                    let toRim = rimDX * rimDX + rimDY * rimDY
                    guard toRim <= 1 else { return 0 }
                    let coreDX = (abs(dx) + inset) / coreX, coreDY = (abs(dy) + inset) / coreY
                    let toCore = coreDX * coreDX + coreDY * coreDY
                    guard toCore > 1 else { return 1 }
                    return 1 - toRim * (toCore - 1) / (toCore - toRim)
                }
            case .rectangle:
                sample = { dx, dy in
                    let toRimX = abs(dx) / radius, toRimY = abs(dy) / radiusY
                    guard toRimX <= 1, toRimY <= 1 else { return 0 }
                    let toCoreX = (abs(dx) + inset) / coreX, toCoreY = (abs(dy) + inset) / coreY
                    let fadedX = toCoreX > 1 ? toRimX * (toCoreX - 1) / (toCoreX - toRimX) : 0
                    let fadedY = toCoreY > 1 ? toRimY * (toCoreY - 1) / (toCoreY - toRimY) : 0
                    return 1 - max(fadedX, fadedY)
                }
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
                let tall = dy / ratio
                let distance = (dx * dx + tall * tall).squareRoot()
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
                let rimDX = dx / radius, rimDY = dy / radiusY
                let toRim = rimDX * rimDX + rimDY * rimDY
                guard toRim <= 1 else { return 0 }
                if tip.antialiased, toRim > fadeStart {
                    return fadeStartCoverage * (1 - toRim) / (1 - fadeStart)
                }
                return profile(toRim)
            }
        }

        let left = Int((centerX - reachX).rounded(.down)), top = Int((centerY - reachY).rounded(.down))
        let width = Int((centerX + reachX).rounded(.up)) - left
        let height = Int((centerY + reachY).rounded(.up)) - top
        let narrowest = min(radius, radiusY) * 2
        let side = !tip.antialiased || narrowest >= Self.supersampledBelow ? 1
            : narrowest < Self.finelySupersampledBelow ? Self.fineSupersampling : Self.supersampling
        let cosine = cos(Double(tip.angle)), sine = sin(Double(tip.angle))
        let density = Double(tip.density)
        var generator = SplitMix64(state: seed)

        var coverage = [Float](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width {
                var sum = 0.0
                for subRow in 0..<side {
                    let dy = Double(top + row) + (Double(subRow) + 0.5) / Double(side) - centerY
                    for subColumn in 0..<side {
                        let dx = Double(left + column) + (Double(subColumn) + 0.5) / Double(side) - centerX
                        sum += sample(cosine * dx - sine * dy, sine * dx + cosine * dy)
                    }
                }
                if density < 1, sum > 0, Double.random(in: 0..<1, using: &generator) > density { continue }
                coverage[row * width + column] = Float(sum / Double(side * side))
            }
        }
        x = left
        y = top
        self.width = width
        self.height = height
        self.coverage = coverage
    }

    /// the picture with its longer side `diameter` pixels; `center` is in canvas points and may fall between pixels
    public init(tip: ImageTip, diameter: CGFloat, center: CGPoint) {
        let scale = Double(tip.scale(diameter: diameter))
        let centerX = Double(center.x), centerY = Double(center.y)
        guard !tip.levels.isEmpty, scale > 0, scale.isFinite, centerX.isFinite, centerY.isFinite else {
            x = 0
            y = 0
            width = 0
            height = 0
            coverage = []
            return
        }
        // the smallest copy still at least as big as the dab
        let halvings = scale < 1 ? Int(-log2(scale)) : 0
        let level = tip.levels[min(halvings, tip.levels.count - 1)]
        // level pixels per canvas pixel
        let perPixelX = Double(level.width) / (Double(tip.width) * scale)
        let perPixelY = Double(level.height) / (Double(tip.height) * scale)
        // bilinear sampling reaches half a level pixel past the picture's edge
        let turned = tip.turnedSize(diameter: diameter)
        let reachX = Double(turned.width) / 2 + 0.5 / min(perPixelX, perPixelY)
        let reachY = Double(turned.height) / 2 + 0.5 / min(perPixelX, perPixelY)
        let left = Int((centerX - reachX).rounded(.down)), top = Int((centerY - reachY).rounded(.down))
        let width = Int((centerX + reachX).rounded(.up)) - left
        let height = Int((centerY + reachY).rounded(.up)) - top
        let cosine = cos(Double(tip.angle)), sine = sin(Double(tip.angle))
        let middleX = Double(level.width) / 2 - 0.5, middleY = Double(level.height) / 2 - 0.5

        var coverage = [Float](repeating: 0, count: width * height)
        level.coverage.withUnsafeBufferPointer { picture in
            // the level's pixel at a column and row, empty outside it
            func pixel(_ column: Int, _ row: Int) -> Double {
                guard column >= 0, row >= 0, column < level.width, row < level.height else { return 0 }
                return Double(picture[row * level.width + column])
            }
            for row in 0..<height {
                let dy = Double(top + row) + 0.5 - centerY
                for column in 0..<width {
                    let dx = Double(left + column) + 0.5 - centerX
                    let across = (cosine * dx - sine * dy) * perPixelX + middleX
                    let down = (sine * dx + cosine * dy) * perPixelY + middleY
                    guard across > -1, down > -1, across < Double(level.width), down < Double(level.height) else { continue }
                    let wholeX = Int(across.rounded(.down)), wholeY = Int(down.rounded(.down))
                    let partX = across - Double(wholeX), partY = down - Double(wholeY)
                    let upper = pixel(wholeX, wholeY) * (1 - partX) + pixel(wholeX + 1, wholeY) * partX
                    let lower = pixel(wholeX, wholeY + 1) * (1 - partX) + pixel(wholeX + 1, wholeY + 1) * partX
                    coverage[row * width + column] = Float(upper * (1 - partY) + lower * partY)
                }
            }
        }
        x = left
        y = top
        self.width = width
        self.height = height
        self.coverage = coverage
    }
}
