import CoreGraphics

/// a smooth curve through control points, with values kept in 0…1
public struct Curve: Sendable, Equatable {
    /// control points in rising x order
    public let points: [CGPoint]
    /// second derivative of the curve at each point
    private let bends: [CGFloat]

    public init(points: [CGPoint]) {
        var rising: [CGPoint] = []
        for point in points.sorted(by: { $0.x < $1.x }) where rising.last.map({ point.x > $0.x }) ?? true {
            rising.append(point)
        }
        self.points = rising

        // natural cubic spline: the curve is straight at both ends
        let count = rising.count
        var bends = [CGFloat](repeating: 0, count: count)
        if count > 2 {
            var upper = [CGFloat](repeating: 0, count: count)
            var right = [CGFloat](repeating: 0, count: count)
            for i in 1..<(count - 1) {
                let before = rising[i].x - rising[i - 1].x
                let after = rising[i + 1].x - rising[i].x
                let slopeChange = (rising[i + 1].y - rising[i].y) / after - (rising[i].y - rising[i - 1].y) / before
                let pivot = 2 * (before + after) - before * upper[i - 1]
                upper[i] = after / pivot
                right[i] = (6 * slopeChange - before * right[i - 1]) / pivot
            }
            for i in stride(from: count - 2, through: 1, by: -1) {
                bends[i] = right[i] - upper[i] * bends[i + 1]
            }
        }
        self.bends = bends
    }

    /// the curve's height at `x`; `x` outside the points takes the nearest end's height
    public func callAsFunction(_ x: CGFloat) -> CGFloat {
        guard let first = points.first, let last = points.last else { return min(max(x, 0), 1) }
        guard points.count > 1 else { return min(max(first.y, 0), 1) }
        let x = min(max(x, first.x), last.x)

        // segment holding x
        var i = 0
        while i < points.count - 2, x >= points[i + 1].x { i += 1 }
        let a = points[i], b = points[i + 1]
        let width = b.x - a.x
        let toB = b.x - x, fromA = x - a.x
        let y = (bends[i] * toB * toB * toB + bends[i + 1] * fromA * fromA * fromA) / (6 * width)
            + (a.y / width - bends[i] * width / 6) * toB
            + (b.y / width - bends[i + 1] * width / 6) * fromA
        return min(max(y, 0), 1)
    }
}
