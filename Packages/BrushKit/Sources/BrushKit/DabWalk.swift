import CoreGraphics

/// how far apart dabs land, in the two forms a .kpp stores
public enum DabSpacing: Sendable, Equatable {
    /// share of the dab's width and height
    case relative(CGFloat)
    /// grows with the square root of the dab's width and height
    case auto(coefficient: CGFloat)

    /// dab sides shorter than this get auto spacing in proportion to their length
    static let autoProportionalBelow: CGFloat = 1

    /// distance between dabs along each axis, for the box around a turned dab
    public func distances(for size: CGSize) -> CGSize {
        CGSize(width: distance(along: size.width), height: distance(along: size.height))
    }

    private func distance(along side: CGFloat) -> CGFloat {
        switch self {
        case .relative(let share): share * side
        case .auto(let coefficient): coefficient * (side < Self.autoProportionalBelow ? side : side.squareRoot())
        }
    }
}

/// finds where dabs land along a stroke's path
public struct DabWalk: Sendable {
    /// distance to the next dab along each axis
    public var distances: CGSize
    /// radians the dab is turned on top of its tip's own angle
    public var turn: CGFloat = 0
    /// path covered along each axis since the last dab
    private var travel = CGSize.zero
    /// path length since the last dab
    private var length: CGFloat = 0

    /// pixels between dabs at the least, along each axis
    static let smallestDistance: CGFloat = 0.5

    public init(distances: CGSize = .zero) {
        self.distances = distances
    }

    /// share of the way from `start` to `end` where the next dab lands, or nil when the segment ends first
    public mutating func next(from start: CGPoint, to end: CGPoint) -> CGFloat? {
        let x = end.x - start.x, y = end.y - start.y
        let segment = (x * x + y * y).squareRoot()
        guard segment > 0 else { return nil }
        // the segment along the turned dab's width and height
        let across = abs(cos(turn) * x - sin(turn) * y), down = abs(sin(turn) * x + cos(turn) * y)
        let reachX = max(distances.width, Self.smallestDistance), reachY = max(distances.height, Self.smallestDistance)

        var share: CGFloat = 0
        if reachX == reachY {
            share = (reachX - length) / segment
        } else {
            // the dab lands where the travel crosses an ellipse with the two distances as radii
            let travelX = travel.width / reachX, travelY = travel.height / reachY
            let outside = travelX * travelX + travelY * travelY - 1
            if outside < 0 {
                let stepX = across / reachX, stepY = down / reachY
                let steps = stepX * stepX + stepY * stepY
                let aligned = travelX * stepX + travelY * stepY
                share = (-aligned + (aligned * aligned - steps * outside).squareRoot()) / steps
            }
        }
        guard share <= 1 else {
            travel.width += across
            travel.height += down
            length += segment
            return nil
        }
        travel = .zero
        length = 0
        return max(share, 0)
    }
}
