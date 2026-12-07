import CoreGraphics

/// what the pencil is doing where a dab lands
public struct DabInput: Sendable {
    /// 0…1
    public var pressure: CGFloat

    public init(pressure: CGFloat) {
        self.pressure = pressure
    }
}

/// a pencil reading a .kpp option can follow
public enum Sensor: Sendable, Equatable {
    case pressure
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
        var value = strength
        for entry in sensors {
            switch entry.sensor {
            case .pressure: value *= entry.curve(input.pressure)
            }
        }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
