import CoreGraphics
import Testing
@testable import BrushKit

private let pressures = stride(from: CGFloat(0), through: 1, by: 0.125)

private func curve(from start: CGFloat, to end: CGFloat) -> Curve {
    Curve(points: [CGPoint(x: 0, y: start), CGPoint(x: 1, y: end)])
}

@Test func optionWithoutSensorsGivesItsStrength() {
    let option = DabOption(strength: 0.5)
    for pressure in pressures {
        #expect(option.scale(for: DabInput(pressure: pressure)) == option.strength)
    }
}

@Test func higherCurveGivesAHigherValue() {
    let low = DabOption(sensors: [SensorCurve(.pressure, curve: curve(from: 0, to: 0.5))])
    let high = DabOption(sensors: [SensorCurve(.pressure, curve: curve(from: 0.25, to: 1))])
    for pressure in pressures {
        let input = DabInput(pressure: pressure)
        #expect(high.scale(for: input) > low.scale(for: input))
    }
}

@Test func valueStaysInsideTheRange() {
    let range: ClosedRange<CGFloat> = 0.25...0.75
    let weak = DabOption(strength: range.lowerBound / 2, sensors: [SensorCurve(.pressure)], range: range)
    let strong = DabOption(strength: range.upperBound * 2, sensors: [SensorCurve(.pressure)], range: range)
    for pressure in pressures {
        let input = DabInput(pressure: pressure)
        #expect(range.contains(weak.scale(for: input)))
        #expect(range.contains(strong.scale(for: input)))
    }
}
