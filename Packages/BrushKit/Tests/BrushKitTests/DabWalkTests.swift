import CoreGraphics
import Testing
@testable import BrushKit

/// dabs a walk lands along a path through `points`
private func dabs(_ distances: CGSize, along points: [CGPoint]) -> Int {
    var walk = DabWalk(distances: distances)
    var count = 0
    for (start, end) in zip(points, points.dropFirst()) {
        var from = start
        while let share = walk.next(from: from, to: end) {
            count += 1
            from = CGPoint(x: from.x + (end.x - from.x) * share, y: from.y + (end.y - from.y) * share)
        }
    }
    return count
}

private let length: CGFloat = 100
private let pieces = 37

@Test(arguments: [CGSize(width: 3, height: 3), CGSize(width: 3, height: 7)])
func pathGivesTheSameDabsInOneSegmentOrMany(distances: CGSize) {
    let end = CGPoint(x: length, y: length / 2)
    let whole = dabs(distances, along: [.zero, end])
    let split = (0...pieces).map { CGPoint(x: end.x * CGFloat($0) / CGFloat(pieces), y: end.y * CGFloat($0) / CGFloat(pieces)) }
    #expect(whole > 0)
    // a dab due exactly where two pieces meet may fall on either side of rounding
    #expect(abs(dabs(distances, along: split) - whole) <= 1)
}

@Test func widerDistancePutsMoreDabsOnAnUpAndDownPath() {
    let wide = CGSize(width: 8, height: 2)
    let sideways = dabs(wide, along: [.zero, CGPoint(x: length, y: 0)])
    let upAndDown = dabs(wide, along: [.zero, CGPoint(x: 0, y: length)])
    #expect(upAndDown > sideways)
}

@Test func zeroSpacingStillFinishes() {
    let distances = DabSpacing.relative(0).distances(for: CGSize(width: 10, height: 10))
    let count = dabs(distances, along: [.zero, CGPoint(x: length, y: 0)])
    #expect(count > 0)
    #expect(count <= Int(length / DabWalk.smallestDistance))
}

@Test func doublingTheDabDoublesARelativeDistanceAndLessThanDoublesAnAutoOne() {
    let small = CGSize(width: 20, height: 10), big = CGSize(width: 40, height: 20)
    let relative = DabSpacing.relative(0.1), auto = DabSpacing.auto(coefficient: 0.1)
    #expect(abs(relative.distances(for: big).width - 2 * relative.distances(for: small).width) < 1e-9)
    #expect(auto.distances(for: big).width > auto.distances(for: small).width)
    #expect(auto.distances(for: big).width < 2 * auto.distances(for: small).width)
}

@Test func quarterTurnSwapsWhichPathGetsMoreDabs() {
    func count(to end: CGPoint) -> Int {
        var walk = DabWalk(distances: CGSize(width: 8, height: 2))
        walk.turn = .pi / 2
        var count = 0, from = CGPoint.zero
        while let share = walk.next(from: from, to: end) {
            count += 1
            from = CGPoint(x: from.x + (end.x - from.x) * share, y: from.y + (end.y - from.y) * share)
        }
        return count
    }
    #expect(count(to: CGPoint(x: length, y: 0)) > count(to: CGPoint(x: 0, y: length)))
}

/// a walk whose last dab landed at the origin heading right
private func headingRight() -> DabWalk {
    var walk = DabWalk()
    walk.landed(at: .zero, angle: 0)
    return walk
}

@Test func straightPathGetsNoFan() {
    #expect(DabWalk().fan(to: CGPoint(x: -length, y: 0), step: .pi / 6).isEmpty)
    #expect(headingRight().fan(to: CGPoint(x: length, y: 0), step: .pi / 6).isEmpty)
}

@Test func doublingBackFansMoreWithASmallerStep() {
    let back = CGPoint(x: -length, y: 1)
    let wide = headingRight().fan(to: back, step: .pi / 2)
    let fine = headingRight().fan(to: back, step: .pi / 6)
    #expect(wide.count == 1)
    #expect(fine.count > wide.count)
}

@Test func fanAnglesMoveTowardTheNewDirection() {
    let fan = headingRight().fan(to: CGPoint(x: 0, y: length), step: .pi / 16)
    #expect(!fan.isEmpty)
    for (a, b) in zip(fan, fan.dropFirst()) {
        #expect(b.angle > a.angle)
        #expect(b.share > a.share)
    }
    #expect(fan.allSatisfy { $0.angle > 0 && $0.angle < .pi / 2 && (0...1).contains($0.share) })
}

@Test func directionKeepsTheLastAngleWhenThePointHasNotMoved() {
    var walk = DabWalk()
    walk.landed(at: CGPoint(x: 5, y: 5), angle: 1)
    #expect(walk.direction(to: CGPoint(x: 5, y: 5)) == 1)
    #expect(walk.direction(to: CGPoint(x: 5, y: 6)) != 1)
}
