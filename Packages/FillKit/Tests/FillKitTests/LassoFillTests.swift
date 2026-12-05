import Testing
@testable import FillKit

private let size = 60

private func mask(_ covered: (Int, Int) -> Bool) -> Mask {
    var out = Mask(width: size, height: size)
    for y in 0..<size {
        for x in 0..<size where covered(x, y) { out[x, y] = 255 }
    }
    return out
}

/// a square outline from 15 to 44, `thickness` wide, with `hole` pixels missing from its top edge
private func ring(thickness: Int = 1, hole: Int = 0) -> Mask {
    mask { x, y in
        let outer = 15..<45, inner = (15 + thickness)..<(45 - thickness)
        guard outer.contains(x), outer.contains(y), !(inner.contains(x) && inner.contains(y)) else { return false }
        return !(y < 15 + thickness && (28..<28 + hole).contains(x))
    }
}

private let lasso = mask { x, y in (5..<55).contains(x) && (5..<55).contains(y) }

@Test func lassoFillsInsideTheLinesOnly() {
    let out = LassoFill().mask(line: ring(thickness: 2), lasso: lasso)
    #expect(out[30, 30] == 255)
    #expect(out[8, 8] == 0)
    #expect(out[50, 30] == 0)
}

@Test(arguments: [true, false]) func gapClosesAtItsLimitAndLeaksPastIt(narrowAreas: Bool) {
    var fill = LassoFill()
    fill.fillsNarrowAreas = narrowAreas
    #expect(fill.mask(line: ring(hole: fill.gap * 2), lasso: lasso)[30, 30] == 255)
    #expect(fill.mask(line: ring(hole: fill.gap * 2 + 1), lasso: lasso)[30, 30] == 0)
}

@Test func areaTheLassoCutsThroughStaysEmpty() {
    let half = mask { x, y in (5..<30).contains(x) && (5..<55).contains(y) }
    #expect(LassoFill().mask(line: ring(), lasso: half).bounds == nil)
}

@Test func fillReachesUnderTheLineButStopsAtItsMiddle() {
    var fill = LassoFill()
    fill.expand = 12
    fill.antialias = false
    let out = fill.mask(line: ring(thickness: 6), lasso: lasso)
    #expect(out[20, 30] == 255)
    #expect(out[15, 30] == 0)
}

@Test func lineArtIsWhatIsDarkOnWhite() {
    // transparent, opaque white, opaque black
    let picture = RGBAImage(width: 3, height: 1, pixels: [0, 0, 0, 0, 255, 255, 255, 255, 0, 0, 0, 255])
    #expect(LassoFill().lineArt(in: picture).values == [0, 0, 255])
}
