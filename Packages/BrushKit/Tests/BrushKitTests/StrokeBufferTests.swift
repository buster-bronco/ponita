import CoreGraphics
import Testing
@testable import BrushKit

private let side = 100
private let middle = CGPoint(x: 50.5, y: 50.5)

/// a soft-edged dab, so its pixels span the whole range of coverage
private func dab(at center: CGPoint) -> DabMask {
    DabMask(tip: AutoTip(falloff: .gauss, horizontalFade: 0.3, verticalFade: 0.3, antialiased: false),
            diameter: 30, center: center, seed: 0)
}

private func peak(_ buffer: StrokeBuffer) -> Float {
    buffer.coverage.max() ?? 0
}

@Test func repeatedDabSettlesAtItsOpacity() {
    var buffer = StrokeBuffer(width: side, height: side)
    let opacity: CGFloat = 0.6
    for _ in 0..<20 { buffer.stamp(dab(at: middle), opacity: opacity, flow: 1) }
    #expect(abs(peak(buffer) - Float(opacity)) < 1e-5)
}

@Test func weakerDabNeverLowersCoverage() {
    var buffer = StrokeBuffer(width: side, height: side)
    buffer.stamp(dab(at: CGPoint(x: 45.5, y: 50.5)), opacity: 0.8, flow: 1)
    let before = buffer.coverage
    buffer.stamp(dab(at: CGPoint(x: 55.5, y: 50.5)), opacity: 0.3, flow: 1)
    #expect(buffer.coverage != before)
    #expect(zip(buffer.coverage, before).allSatisfy { $0 >= $1 })
}

@Test func lowerFlowBuildsUpMoreSlowly() {
    let opacity: CGFloat = 0.8
    var full = StrokeBuffer(width: side, height: side)
    full.stamp(dab(at: middle), opacity: opacity, flow: 1)

    var thin = StrokeBuffer(width: side, height: side)
    thin.stamp(dab(at: middle), opacity: opacity, flow: 0.25)
    let first = peak(thin)
    thin.stamp(dab(at: middle), opacity: opacity, flow: 0.25)
    let second = peak(thin)

    #expect(first < second)
    #expect(second < peak(full))
}

@Test func dirtyRectHoldsTheDabAndClearEmptiesIt() {
    var buffer = StrokeBuffer(width: side, height: side)
    buffer.stamp(dab(at: middle), opacity: 1, flow: 1)
    #expect(!buffer.dirty.isNull)
    for y in 0..<side {
        for x in 0..<side where buffer.coverage[y * side + x] > 0 {
            #expect(buffer.dirty.contains(CGPoint(x: x, y: y)))
        }
    }

    buffer.clear()
    #expect(buffer.dirty.isNull)
    #expect(buffer.coverage.allSatisfy { $0 == 0 })
}

@Test func dabOffTheCanvasIsClipped() {
    var buffer = StrokeBuffer(width: side, height: side)
    buffer.stamp(dab(at: CGPoint(x: -200, y: -200)), opacity: 1, flow: 1)
    #expect(buffer.dirty.isNull)

    buffer.stamp(dab(at: CGPoint(x: 2, y: 2)), opacity: 1, flow: 1)
    #expect(CGRect(x: 0, y: 0, width: side, height: side).contains(buffer.dirty))
    #expect(peak(buffer) > 0)
}

@Test func pixelsAreTheColourTimesCoverageAndOpacity() {
    var buffer = StrokeBuffer(width: side, height: side)
    buffer.stamp(dab(at: middle), opacity: 1, flow: 1)
    let color = SIMD3<Float>(0.2, 0.5, 0.9), opacity: Float = 0.5
    let rect = buffer.dirty
    let pixels = buffer.pixels(in: rect, color: color, opacity: opacity)
    #expect(pixels.count == Int(rect.width * rect.height) * 4)

    for row in 0..<Int(rect.height) {
        for column in 0..<Int(rect.width) {
            let alpha = buffer.coverage[(Int(rect.minY) + row) * side + Int(rect.minX) + column] * opacity
            let expected = [color.x * alpha, color.y * alpha, color.z * alpha, alpha]
            let start = (row * Int(rect.width) + column) * 4
            #expect(zip(pixels[start..<start + 4], expected).allSatisfy { abs($0 - $1) < 1e-6 })
        }
    }
}
