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

/// direction on screen of the width of a tip turned by `turn`
private func widthAxis(_ turn: CGFloat) -> CGVector {
    CGVector(dx: cos(turn), dy: -sin(turn))
}

/// radians clockwise on screen from `a` to `b`
private func swing(from a: CGVector, to b: CGVector) -> CGFloat {
    atan2(a.dx * b.dy - a.dy * b.dx, a.dx * b.dx + a.dy * b.dy)
}

@Test func swingingThePencilTurnsTheDabByTheSameAngle() {
    let option = DabOption(sensors: [SensorCurve(.tiltDirection)])
    let leans = stride(from: CGFloat(0), to: 2 * .pi, by: .pi / 8).map { CGVector(dx: cos($0), dy: sin($0)) }
    for (a, b) in zip(leans, leans.dropFirst()) {
        let turnA = option.turn(for: DabInput(pressure: 1, tilt: a), canvasRotation: 0)
        let turnB = option.turn(for: DabInput(pressure: 1, tilt: b), canvasRotation: 0)
        #expect(abs(swing(from: widthAxis(turnA), to: widthAxis(turnB)) - swing(from: a, to: b)) < 1e-6)
    }
}

@Test func uprightPencilTurnsTheDabLikeOneLeaningRight() {
    let option = DabOption(sensors: [SensorCurve(.tiltDirection)])
    let upright = option.turn(for: DabInput(pressure: 1), canvasRotation: 0)
    let right = option.turn(for: DabInput(pressure: 1, tilt: CGVector(dx: 1, dy: 0)), canvasRotation: 0)
    #expect(upright == right)
}

@Test func turningTheCanvasTurnsTheDabBackOnScreen() {
    let option = DabOption(sensors: [SensorCurve(.tiltDirection)])
    let input = DabInput(pressure: 1, tilt: CGVector(dx: 1, dy: 2))
    let level = widthAxis(option.turn(for: input, canvasRotation: 0))
    for rotation in stride(from: -CGFloat.pi, through: .pi, by: .pi / 8) {
        let onCanvas = widthAxis(option.turn(for: input, canvasRotation: rotation))
        // the canvas carries the dab clockwise by its rotation
        let onScreen = CGVector(dx: cos(rotation) * onCanvas.dx - sin(rotation) * onCanvas.dy,
                                dy: sin(rotation) * onCanvas.dx + cos(rotation) * onCanvas.dy)
        #expect(abs(swing(from: level, to: onScreen)) < 1e-6)
    }
}

@Test func drawingAngleLaysTheDabsWidthAlongTheStroke() {
    let option = DabOption(sensors: [SensorCurve(.drawingAngle(DrawingAngle()))])
    for angle in stride(from: -CGFloat.pi, to: .pi, by: .pi / 8) {
        let width = widthAxis(option.turn(for: DabInput(pressure: 1, drawingAngle: angle), canvasRotation: 0))
        #expect(abs(swing(from: width, to: CGVector(dx: cos(angle), dy: sin(angle)))) < 1e-6)
    }
}

@Test func drawingAngleIgnoresTheCanvasRotation() {
    let option = DabOption(sensors: [SensorCurve(.drawingAngle(DrawingAngle()))])
    let input = DabInput(pressure: 1, drawingAngle: 0.7)
    let level = widthAxis(option.turn(for: input, canvasRotation: 0))
    for rotation in stride(from: -CGFloat.pi, through: .pi, by: .pi / 8) {
        #expect(abs(swing(from: level, to: widthAxis(option.turn(for: input, canvasRotation: rotation)))) < 1e-6)
    }
}
