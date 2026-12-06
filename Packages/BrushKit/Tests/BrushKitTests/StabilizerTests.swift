import CoreGraphics
import Foundation
import Testing
@testable import BrushKit

/// pen readings 1/240 s apart along `path`, which maps the reading's index to a point
private func readings(_ count: Int, path: (CGFloat) -> CGPoint) -> [PenSample] {
    (0..<count).map { PenSample(point: path(CGFloat($0)), pressure: 1, time: Double($0) / 240) }
}

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
}

/// the smoothed line for `input`, without the tail `finish` would add
private func smoothed(_ input: [PenSample], amount: CGFloat) -> [PenSample] {
    var stabilizer = Stabilizer(amount: amount)
    return input.flatMap { stabilizer.feed($0) }
}

@Test func zeroAmountLeavesInputUnchanged() {
    let input = readings(50) { CGPoint(x: $0 * 3, y: sin($0) * 10) }
    var stabilizer = Stabilizer(amount: 0)
    #expect(input.flatMap { stabilizer.feed($0) } == input)
    #expect(stabilizer.advance(to: 10).isEmpty)
    #expect(stabilizer.finish().isEmpty)
}

@Test func moreSmoothingTrailsFurtherBehindThePen() throws {
    let input = readings(200) { CGPoint(x: $0 * 3, y: 0) }
    let pen = try #require(input.last).point
    let light = try #require(smoothed(input, amount: 0.3).last).point
    let heavy = try #require(smoothed(input, amount: 0.9).last).point
    #expect(distance(light, pen) > 0)
    #expect(distance(heavy, pen) > distance(light, pen))
}

@Test func smoothingFlattensWobble() {
    // a straight line along x with a fast side-to-side shake
    let shake: CGFloat = 5
    let input = readings(400) { CGPoint(x: $0 * 3, y: $0.truncatingRemainder(dividingBy: 2) == 0 ? shake : -shake) }
    let wobble = smoothed(input, amount: 0.5).dropFirst(200).map { abs($0.point.y) }.max() ?? .infinity
    #expect(wobble < shake)
}

@Test func lineReachesARestingPen() throws {
    let input = readings(100) { CGPoint(x: $0 * 3, y: $0) }
    let pen = try #require(input.last)
    var stabilizer = Stabilizer(amount: 0.8)
    for sample in input { _ = stabilizer.feed(sample) }

    let caughtUp = try #require(stabilizer.advance(to: pen.time + 5).last)
    #expect(distance(caughtUp.point, pen.point) < 0.001)
    #expect(stabilizer.advance(to: pen.time + 10).isEmpty)
    #expect(stabilizer.finish().isEmpty)
}

@Test func finishRunsTheLineOutToTheLiftPoint() throws {
    let input = readings(100) { CGPoint(x: $0 * 3, y: $0) }
    let pen = try #require(input.last)
    var stabilizer = Stabilizer(amount: 0.8)
    for sample in input { _ = stabilizer.feed(sample) }

    let end = try #require(stabilizer.finish().last)
    #expect(distance(end.point, pen.point) < 0.001)
}
