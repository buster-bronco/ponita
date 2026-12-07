import CoreGraphics
import Testing
@testable import BrushKit

/// odd, so the last pixel inside the rim sits half a pixel from it
private let diameter: CGFloat = 41
/// on a pixel's centre, so one pixel sits exactly at the dab's centre
private let center = CGPoint(x: 50.5, y: 50.5)
/// pixels from the centre pixel to the last one inside the rim
private let rim = Int(diameter / 2)

private let falling = Curve(points: [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0)])
private let flat = Curve(points: [CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)])

private func tip(_ falloff: AutoTip.Falloff, fade: CGFloat, antialiased: Bool = false) -> AutoTip {
    AutoTip(falloff: falloff, horizontalFade: fade, verticalFade: fade, antialiased: antialiased)
}

private func mask(_ tip: AutoTip, diameter: CGFloat = diameter, center: CGPoint = center, seed: UInt64 = 0) -> DabMask {
    DabMask(tip: tip, diameter: diameter, center: center, seed: seed)
}

/// coverage of the pixel `offset` pixels right of the dab's centre and `down` pixels below it
private func coverage(_ tip: AutoTip, at offset: Int, down: Int = 0) -> Float {
    let mask = mask(tip)
    let x = Int(center.x) + offset - mask.x, y = Int(center.y) + down - mask.y
    guard (0..<mask.width).contains(x), (0..<mask.height).contains(y) else { return 0 }
    return mask.coverage[y * mask.width + x]
}

@Test(arguments: [AutoTip.Falloff.plain, .gauss, .curve(falling)])
func dabIsFullAtTheCentreAndEmptyPastTheRim(falloff: AutoTip.Falloff) {
    let tip = tip(falloff, fade: 0.5)
    #expect(abs(coverage(tip, at: 0) - 1) < 1e-5)

    let mask = mask(tip)
    for y in 0..<mask.height {
        for x in 0..<mask.width {
            let dx = CGFloat(mask.x + x) + 0.5 - center.x, dy = CGFloat(mask.y + y) + 0.5 - center.y
            if hypot(dx, dy) > diameter / 2 {
                #expect(mask.coverage[y * mask.width + x] == 0)
            }
        }
    }
}

@Test(arguments: [AutoTip.Falloff.plain, .gauss])
func fullFadeIsSolidToTheRim(falloff: AutoTip.Falloff) {
    let hard = tip(falloff, fade: 1)
    #expect(coverage(hard, at: rim) == coverage(hard, at: 0))
}

@Test(arguments: [AutoTip.Falloff.plain, .gauss])
func lowerFadeCoversLessAtMidRadius(falloff: AutoTip.Falloff) {
    #expect(coverage(tip(falloff, fade: 0.2), at: rim / 2) < coverage(tip(falloff, fade: 0.8), at: rim / 2))
}

@Test func higherCurveCoversMore() {
    let low = Curve(points: [CGPoint(x: 0, y: 0.3), CGPoint(x: 1, y: 0)])
    let high = Curve(points: [CGPoint(x: 0, y: 0.9), CGPoint(x: 1, y: 0)])
    #expect(coverage(tip(.curve(low), fade: 1), at: rim / 2) < coverage(tip(.curve(high), fade: 1), at: rim / 2))
}

@Test(arguments: [AutoTip.Falloff.plain, .gauss, .curve(flat)])
func antialiasingFadesTheRim(falloff: AutoTip.Falloff) {
    let hard = coverage(tip(falloff, fade: 1), at: rim)
    let smooth = coverage(tip(falloff, fade: 1, antialiased: true), at: rim)
    #expect(smooth > 0)
    #expect(smooth < hard)
}

@Test func smallAntialiasedDabStillMarksBetweenPixels() {
    // smaller than a pixel and centred on a pixel corner, so no pixel centre is inside it
    let corner = CGPoint(x: 50, y: 50)
    let aliased = mask(tip(.plain, fade: 1), diameter: 0.6, center: corner)
    let smooth = mask(tip(.plain, fade: 1, antialiased: true), diameter: 0.6, center: corner)
    #expect(aliased.coverage.allSatisfy { $0 == 0 })
    #expect(smooth.coverage.contains { $0 > 0 })
}

@Test func rectangleCoversTheCornersAnEllipseLeavesEmpty() {
    var rectangle = tip(.plain, fade: 1)
    rectangle.shape = .rectangle
    #expect(coverage(tip(.plain, fade: 1), at: rim, down: rim) == 0)
    #expect(coverage(rectangle, at: rim, down: rim) == coverage(rectangle, at: 0))
}

@Test func antialiasingFadesARectanglesRim() {
    var hard = tip(.plain, fade: 1)
    hard.shape = .rectangle
    var smooth = hard
    smooth.antialiased = true
    #expect(coverage(smooth, at: rim) > 0)
    #expect(coverage(smooth, at: rim) < coverage(hard, at: rim))
}

@Test(arguments: [AutoTip.Falloff.plain, .gauss, .curve(flat)])
func lowerRatioMakesTheDabShorterAndNoNarrower(falloff: AutoTip.Falloff) {
    var squashed = tip(falloff, fade: 1)
    squashed.ratio = 0.5
    #expect(coverage(squashed, at: rim) > 0)
    #expect(coverage(squashed, at: 0, down: rim) == 0)
    #expect(mask(squashed).height < mask(tip(falloff, fade: 1)).height)
    #expect(mask(squashed).width == mask(tip(falloff, fade: 1)).width)
}

@Test func quarterTurnStandsASquashedTipUpright() {
    var lying = tip(.plain, fade: 1)
    lying.ratio = 0.5
    var standing = lying
    standing.angle = .pi / 2
    #expect(coverage(standing, at: 0, down: rim) > 0)
    #expect(coverage(standing, at: rim) == 0)
    #expect(mask(standing).width == mask(lying).height)
    #expect(mask(standing).height == mask(lying).width)
}

@Test func densityEmptiesSomeCoveredPixelsAndRaisesNone() {
    var thin = tip(.plain, fade: 1)
    thin.density = 0.5
    let full = mask(tip(.plain, fade: 1)), thinned = mask(thin)
    #expect(zip(thinned.coverage, full.coverage).allSatisfy { $0 == 0 || $0 == $1 })
    let kept = thinned.coverage.count { $0 > 0 }
    #expect(kept > 0)
    #expect(kept < full.coverage.count { $0 > 0 })
}

@Test func seedDecidesWhichPixelsDensityDrops() {
    var thin = tip(.plain, fade: 1)
    thin.density = 0.5
    #expect(mask(thin, seed: 1).coverage == mask(thin, seed: 1).coverage)
    #expect(mask(thin, seed: 1).coverage != mask(thin, seed: 2).coverage)
}
