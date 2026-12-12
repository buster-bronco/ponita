import CoreGraphics
import Testing
@testable import BrushKit

private let side = 8

/// a pattern of stripes, dark on even columns
private let stripes = (0..<side * side).map { $0 % 2 == 0 ? Float(0.2) : 0.8 }

/// a dab covering every pixel fully, so the texture alone shapes it
private func solid(at center: CGPoint) -> DabMask {
    DabMask(tip: ImageTip(width: 4, height: 4, coverage: [Float](repeating: 1, count: 16)),
            diameter: 12, center: center)
}

private func coverage(of mask: DabMask, at x: Int, _ y: Int) -> Float? {
    let column = x - mask.x, row = y - mask.y
    guard (0..<mask.width).contains(column), (0..<mask.height).contains(row) else { return nil }
    return mask.coverage[row * mask.width + column]
}

@Test func grainStaysFixedToTheCanvas() {
    let texture = Texture(width: side, height: side, tone: stripes)
    var first = solid(at: CGPoint(x: 20, y: 20)), second = solid(at: CGPoint(x: 23, y: 21))
    texture.apply(to: &first, strength: 1, offset: (0, 0))
    texture.apply(to: &second, strength: 1, offset: (0, 0))
    var shared = 0
    for y in 0..<40 {
        for x in 0..<40 {
            guard let a = coverage(of: first, at: x, y), let b = coverage(of: second, at: x, y),
                  a > 0, b > 0, coverage(of: solid(at: CGPoint(x: 20, y: 20)), at: x, y) == 1,
                  coverage(of: solid(at: CGPoint(x: 23, y: 21)), at: x, y) == 1
            else { continue }
            #expect(a == b)
            shared += 1
        }
    }
    #expect(shared > 0)
}

@Test func invertSwapsWhichPixelsLoseCoverage() {
    let center = CGPoint(x: 20, y: 20)
    var plain = solid(at: center), inverted = solid(at: center)
    Texture(width: side, height: side, tone: stripes).apply(to: &plain, strength: 1, offset: (0, 0))
    Texture(width: side, height: side, tone: stripes, invert: true).apply(to: &inverted, strength: 1, offset: (0, 0))
    let (even, odd) = ((20, 20), (21, 20))
    #expect(coverage(of: plain, at: even.0, even.1)! < coverage(of: plain, at: odd.0, odd.1)!)
    #expect(coverage(of: inverted, at: even.0, even.1)! > coverage(of: inverted, at: odd.0, odd.1)!)
}

@Test func cutoffClearsOrFillsGrainOutsideItsRange() {
    let center = CGPoint(x: 20, y: 20)
    let range: ClosedRange<Float> = 0.5...1
    var cleared = solid(at: center), filled = solid(at: center)
    Texture(width: side, height: side, tone: stripes, cutoff: .clear(range)).apply(to: &cleared, strength: 1, offset: (0, 0))
    Texture(width: side, height: side, tone: stripes, cutoff: .fill(range)).apply(to: &filled, strength: 1, offset: (0, 0))
    let whole = solid(at: center)
    for index in whole.coverage.indices where whole.coverage[index] == 1 && (whole.x + index % whole.width) % 2 == 0 {
        #expect(cleared.coverage[index] == 0)
        #expect(filled.coverage[index] == 1)
    }
}

@Test func softTexturingAtNoStrengthLeavesTheDabWhole() {
    let center = CGPoint(x: 20, y: 20)
    for mode in [Texture.Mode.multiply, .subtract] {
        var mask = solid(at: center)
        Texture(width: side, height: side, tone: stripes, mode: mode, soft: true).apply(to: &mask, strength: 0, offset: (0, 0))
        #expect(mask.coverage == solid(at: center).coverage)
    }
}
