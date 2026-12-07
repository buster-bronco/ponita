import CoreGraphics
import Foundation

/// what the pencil is doing where a dab lands
public struct DabInput: Sendable {
    /// 0…1
    public var pressure: CGFloat
    /// degrees the pencil leans from upright, toward the screen's right and toward its bottom
    public var tilt: CGVector

    /// lean an upright pencil counts as having, toward the screen's right
    public static let uprightLean = CGVector(dx: 1, dy: 0)

    public init(pressure: CGFloat, tilt: CGVector = .zero) {
        self.pressure = pressure
        self.tilt = tilt
    }

    /// radians from −π to π: 0 leaning toward the bottom of the screen, growing clockwise
    public var tiltDirection: CGFloat {
        let lean = tilt == .zero ? Self.uprightLean : tilt
        return atan2(-lean.dx, lean.dy)
    }
}

/// a pencil reading a .kpp option can follow
public enum Sensor: Sendable, Equatable {
    case pressure
    case tiltDirection
}

/// a sensor and the curve its reading passes through
public struct SensorCurve: Sendable, Equatable {
    public var sensor: Sensor
    public var curve: Curve

    public init(_ sensor: Sensor, curve: Curve = Curve(points: [.zero, CGPoint(x: 1, y: 1)])) {
        self.sensor = sensor
        self.curve = curve
    }
}

/// a brush setting that follows the pencil, with the fields a .kpp option stores
public struct DabOption: Sendable, Equatable {
    /// the option's value with every sensor at its fullest
    public var strength: CGFloat
    /// empty when the option ignores the pencil
    public var sensors: [SensorCurve]
    /// values the option can take
    public var range: ClosedRange<CGFloat>

    /// range of the options stored as a share
    public static let shareRange: ClosedRange<CGFloat> = 0...1

    public init(strength: CGFloat = 1, sensors: [SensorCurve] = [], range: ClosedRange<CGFloat> = shareRange) {
        self.strength = strength
        self.sensors = sensors
        self.range = range
    }

    /// the option's value as a size, opacity or amount
    public func scale(for input: DabInput) -> CGFloat {
        let (scaling, additive) = parts(for: input)
        let value = strength * (scaling ?? 1) * (additive.map { (1 + $0) / 2 } ?? 1)
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// the option's value as radians a dab is turned, on a canvas shown turned clockwise by `canvasRotation`
    public func turn(for input: DabInput, canvasRotation: CGFloat) -> CGFloat {
        let (scaling, additive) = parts(for: input)
        let halfTurns = -canvasRotation / .pi + strength * ((additive ?? 0) - (scaling.map { 2 * $0 - 1 } ?? 0))
        // wrapped into −1…1
        let wrapped = halfTurns - 2 * ((halfTurns + 1) / 2).rounded(.down)
        return (1 - wrapped) * .pi
    }

    /// the sensors' readings through their curves: 0…1 ones multiplied, −1…1 ones added; nil without a sensor of that kind
    private func parts(for input: DabInput) -> (scaling: CGFloat?, additive: CGFloat?) {
        var scaling: CGFloat?, additive: CGFloat?
        for entry in sensors {
            switch entry.sensor {
            case .pressure:
                scaling = (scaling ?? 1) * entry.curve(input.pressure)
            case .tiltDirection:
                // the curve sees the direction as 0…1
                additive = (additive ?? 0) + 2 * entry.curve(input.tiltDirection / (2 * .pi) + 0.5) - 1
            }
        }
        return (scaling, additive)
    }
}
