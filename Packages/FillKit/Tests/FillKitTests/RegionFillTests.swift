import Testing
@testable import FillKit

private let white: [UInt8] = [255, 255, 255, 255]
private let black: [UInt8] = [0, 0, 0, 255]

/// a white image with `color` set on the pixels where `paint` is true
private func image(_ color: [UInt8] = black, size: Int = 20, paint: (Int, Int) -> Bool) -> RGBAImage {
    var pixels: [UInt8] = []
    for y in 0..<size {
        for x in 0..<size { pixels += paint(x, y) ? color : white }
    }
    return RGBAImage(width: size, height: size, pixels: pixels)
}

/// a one-pixel square outline from 5 to 14
private func ring(x: Int, y: Int) -> Bool {
    (5...14).contains(x) && (5...14).contains(y) && (x == 5 || x == 14 || y == 5 || y == 14)
}

@Test func contiguousFillStopsAtBorderUntilThresholdPassesIt() {
    let grey: [UInt8] = [200, 200, 200, 255]
    let picture = image(grey, paint: ring)
    var fill = RegionFill()
    let inside = fill.mask(in: picture, x: 10, y: 10, contiguous: true)
    #expect(inside[10, 10] == 255)
    #expect(inside[1, 1] == 0)
    fill.threshold = 30
    #expect(fill.mask(in: picture, x: 10, y: 10, contiguous: true)[1, 1] == 255)
}

@Test func gapClosesAtItsLimitAndLeaksPastIt() {
    var fill = RegionFill()
    fill.gap = 2
    let closed = image { x, y in ring(x: x, y: y) && !(y == 5 && (9..<9 + fill.gap).contains(x)) }
    let inside = fill.mask(in: closed, x: 10, y: 10, contiguous: true)
    #expect(inside[6, 6] == 255)
    #expect(inside[1, 1] == 0)
    let leaky = image { x, y in ring(x: x, y: y) && !(y == 5 && (8..<8 + fill.gap + 2).contains(x)) }
    #expect(fill.mask(in: leaky, x: 10, y: 10, contiguous: true)[1, 1] == 255)
}

@Test func boundaryColorFillCrossesOtherColorsAndStopsAtIt() {
    let red: [UInt8] = [255, 0, 0, 255]
    var picture = image(paint: ring)
    picture.pixels.replaceSubrange((8 * 20 + 8) * 4..<(8 * 20 + 9) * 4, with: red)
    var fill = RegionFill()
    #expect(fill.mask(in: picture, x: 10, y: 10, contiguous: true)[8, 8] == 0)
    fill.boundaryColor = picture.pixel(x: 5, y: 5)
    let mask = fill.mask(in: picture, x: 10, y: 10, contiguous: true)
    #expect(mask[8, 8] == 255)
    #expect(mask[5, 5] == 0)
    #expect(mask[1, 1] == 0)
}

@Test func growMovesTheEdgeOutAndIn() {
    let picture = image(paint: ring)
    var fill = RegionFill()
    let inside = fill.mask(in: picture, x: 10, y: 10, contiguous: true)
    #expect(inside[5, 10] == 0)
    fill.grow = 2
    #expect(fill.adjusted(inside, in: picture)[5, 10] == 255)
    fill.grow = -2
    let shrunk = fill.adjusted(inside, in: picture)
    #expect(shrunk[6, 10] == 0)
    #expect(shrunk[10, 10] == 255)
}

@Test func growStopsAtTheDarkestPixels() {
    let picture = image(paint: ring)
    var fill = RegionFill()
    let inside = fill.mask(in: picture, x: 10, y: 10, contiguous: true)
    fill.grow = 3
    #expect(fill.adjusted(inside, in: picture)[3, 10] == 255)
    fill.stopsAtDarkest = true
    let stopped = fill.adjusted(inside, in: picture)
    #expect(stopped[5, 10] == 255)
    #expect(stopped[3, 10] == 0)
}

@Test func featherLeavesTheEdgePartlyCovered() {
    let picture = image(paint: ring)
    var fill = RegionFill()
    let inside = fill.mask(in: picture, x: 10, y: 10, contiguous: true)
    fill.feather = 2
    #expect((1..<255).contains(fill.adjusted(inside, in: picture)[6, 10]))
}

@Test func antialiasingAddsASoftPixelAroundTheEdge() {
    let picture = image(paint: ring)
    var fill = RegionFill()
    let inside = fill.mask(in: picture, x: 10, y: 10, contiguous: true)
    let soft = fill.adjusted(inside, in: picture)
    #expect((1..<255).contains(soft[5, 10]))
    #expect(soft[10, 10] == 255)
    fill.antialias = false
    #expect(fill.adjusted(inside, in: picture)[5, 10] == 0)
}

@Test func similarColorsReachDisjointRegions() {
    let picture = image(paint: ring)
    let mask = RegionFill().mask(in: picture, x: 10, y: 10, contiguous: false)
    #expect(mask[1, 1] == 255)
    #expect(mask[5, 5] == 0)
}

@Test func lowSpreadFadesSimilarColors() {
    let offWhite: [UInt8] = [245, 245, 245, 255]
    let picture = image(offWhite) { x, _ in x >= 10 }
    var fill = RegionFill()
    fill.threshold = 20
    fill.spread = 0
    let mask = fill.mask(in: picture, x: 2, y: 2, contiguous: true)
    #expect(mask[2, 2] == 255)
    #expect((1..<255).contains(mask[15, 2]))
}

@Test func dilationIsRoundAndErosionUndoesIt() {
    var dot = Mask(width: 20, height: 20)
    dot[10, 10] = 255
    let grown = dot.dilated(by: 4)
    #expect(grown[14, 10] == 255)
    #expect(grown[10, 6] == 255)
    #expect(grown[14, 14] == 0)
    #expect(grown.eroded(by: 4) == dot)
}
