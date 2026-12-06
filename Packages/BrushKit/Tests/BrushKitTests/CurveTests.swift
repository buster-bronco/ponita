import CoreGraphics
import Testing
@testable import BrushKit

@Test func curvePassesThroughItsPoints() {
    let points = [CGPoint(x: 0, y: 0.2), CGPoint(x: 0.3, y: 0.9), CGPoint(x: 0.6, y: 0.4), CGPoint(x: 1, y: 0.7)]
    let curve = Curve(points: points)
    for point in points {
        #expect(abs(curve(point.x) - point.y) < 1e-9)
    }
}

@Test func curveStaysBetweenZeroAndOne() {
    // flat runs next to steep climbs, where an unclamped spline overshoots
    let curve = Curve(points: [
        CGPoint(x: 0, y: 0), CGPoint(x: 0.1, y: 1), CGPoint(x: 0.2, y: 1),
        CGPoint(x: 0.8, y: 0), CGPoint(x: 0.9, y: 0), CGPoint(x: 1, y: 1),
    ])
    let steps = 200
    for step in 0...steps {
        let y = curve(CGFloat(step) / CGFloat(steps))
        #expect(y >= 0 && y <= 1)
    }
}

@Test func twoPointsMakeAStraightLine() {
    let curve = Curve(points: [CGPoint(x: 0, y: 0.2), CGPoint(x: 1, y: 0.8)])
    #expect(abs(curve(0.5) - (curve(0) + curve(1)) / 2) < 1e-9)
}
