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

private func tip(_ falloff: RoundTip.Falloff, fade: CGFloat, antialiased: Bool = false) -> RoundTip {
    RoundTip(falloff: falloff, horizontalFade: fade, verticalFade: fade, antialiased: antialiased)
}

/// coverage of the pixel `offset` pixels right of the dab's centre
private func coverage(_ tip: RoundTip, at offset: Int) -> Float {
    let mask = DabMask(tip: tip, diameter: diameter, center: center)
    let x = Int(center.x) + offset - mask.x, y = Int(center.y) - mask.y
    guard (0..<mask.width).contains(x), (0..<mask.height).contains(y) else { return 0 }
    return mask.coverage[y * mask.width + x]
}

@Test(arguments: [RoundTip.Falloff.plain, .gauss, .curve(falling)])
func dabIsFullAtTheCentreAndEmptyPastTheRim(falloff: RoundTip.Falloff) {
    let tip = tip(falloff, fade: 0.5)
    #expect(abs(coverage(tip, at: 0) - 1) < 1e-5)

    let mask = DabMask(tip: tip, diameter: diameter, center: center)
    for y in 0..<mask.height {
        for x in 0..<mask.width {
            let dx = CGFloat(mask.x + x) + 0.5 - center.x, dy = CGFloat(mask.y + y) + 0.5 - center.y
            if hypot(dx, dy) > diameter / 2 {
                #expect(mask.coverage[y * mask.width + x] == 0)
            }
        }
    }
}

@Test(arguments: [RoundTip.Falloff.plain, .gauss])
func fullFadeIsSolidToTheRim(falloff: RoundTip.Falloff) {
    let hard = tip(falloff, fade: 1)
    #expect(coverage(hard, at: rim) == coverage(hard, at: 0))
}

@Test(arguments: [RoundTip.Falloff.plain, .gauss])
func lowerFadeCoversLessAtMidRadius(falloff: RoundTip.Falloff) {
    #expect(coverage(tip(falloff, fade: 0.2), at: rim / 2) < coverage(tip(falloff, fade: 0.8), at: rim / 2))
}

@Test func higherCurveCoversMore() {
    let low = Curve(points: [CGPoint(x: 0, y: 0.3), CGPoint(x: 1, y: 0)])
    let high = Curve(points: [CGPoint(x: 0, y: 0.9), CGPoint(x: 1, y: 0)])
    #expect(coverage(tip(.curve(low), fade: 1), at: rim / 2) < coverage(tip(.curve(high), fade: 1), at: rim / 2))
}

@Test(arguments: [RoundTip.Falloff.plain, .gauss, .curve(flat)])
func antialiasingFadesTheRim(falloff: RoundTip.Falloff) {
    let hard = coverage(tip(falloff, fade: 1), at: rim)
    let smooth = coverage(tip(falloff, fade: 1, antialiased: true), at: rim)
    #expect(smooth > 0)
    #expect(smooth < hard)
}

@Test func smallAntialiasedDabStillMarksBetweenPixels() {
    // smaller than a pixel and centred on a pixel corner, so no pixel centre is inside it
    let corner = CGPoint(x: 50, y: 50)
    let aliased = DabMask(tip: tip(.plain, fade: 1), diameter: 0.6, center: corner)
    let smooth = DabMask(tip: tip(.plain, fade: 1, antialiased: true), diameter: 0.6, center: corner)
    #expect(aliased.coverage.allSatisfy { $0 == 0 })
    #expect(smooth.coverage.contains { $0 > 0 })
}
