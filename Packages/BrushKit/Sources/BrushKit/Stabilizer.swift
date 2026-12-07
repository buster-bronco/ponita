import CoreGraphics
import Foundation

/// one pencil reading
public struct PenSample: Sendable, Equatable {
    public var point: CGPoint
    /// 0…1
    public var pressure: CGFloat
    /// degrees the pencil leans from upright, toward the screen's right and toward its bottom
    public var tilt: CGVector
    /// seconds on the touch clock
    public var time: TimeInterval

    public init(point: CGPoint, pressure: CGFloat, tilt: CGVector = .zero, time: TimeInterval) {
        self.point = point
        self.pressure = pressure
        self.tilt = tilt
        self.time = time
    }
}

/// Smooths a stroke by averaging the pen's recent path, so the line trails the pen.
public struct Stabilizer: Sendable {
    /// seconds of pen path averaged at full amount
    public static let longestWindow: TimeInterval = 0.5
    /// seconds between smoothed points
    static let tick: TimeInterval = 1 / 240

    /// how many readings are averaged; 0 leaves the input unchanged
    private let count: Int
    /// pen readings one tick apart, oldest first
    private var recent: [PenSample] = []
    private var pen: PenSample?
    /// time of the newest reading in `recent`
    private var clock: TimeInterval = 0

    /// `amount` is 0…1
    public init(amount: CGFloat) {
        let amount = Double(min(max(amount, 0), 1))
        count = Int((Self.longestWindow * amount * amount / Self.tick).rounded())
    }

    /// smoothed points up to a new pen reading
    public mutating func feed(_ sample: PenSample) -> [PenSample] {
        guard count > 0 else { return [sample] }
        guard let last = pen else {
            recent = Array(repeating: sample, count: count)
            clock = sample.time
            pen = sample
            return [sample]
        }
        pen = sample

        let span = sample.time - last.time
        var smoothed: [PenSample] = []
        while clock + Self.tick <= sample.time {
            // where the pen was at the next tick
            let t = span > 0 ? CGFloat(min(max((clock + Self.tick - last.time) / span, 0), 1)) : 1
            smoothed.append(step(PenSample(
                point: CGPoint(x: last.point.x + (sample.point.x - last.point.x) * t,
                               y: last.point.y + (sample.point.y - last.point.y) * t),
                pressure: last.pressure + (sample.pressure - last.pressure) * t,
                tilt: CGVector(dx: last.tilt.dx + (sample.tilt.dx - last.tilt.dx) * t,
                               dy: last.tilt.dy + (sample.tilt.dy - last.tilt.dy) * t),
                time: 0)))
        }
        return smoothed
    }

    /// smoothed points up to `time` while the pen rests
    public mutating func advance(to time: TimeInterval) -> [PenSample] {
        guard let pen, count > 0 else { return [] }
        var smoothed: [PenSample] = []
        while clock + Self.tick <= time {
            if settled {
                clock += ((time - clock) / Self.tick).rounded(.down) * Self.tick
                break
            }
            smoothed.append(step(pen))
        }
        return smoothed
    }

    /// the rest of the line, out to the pen's last reading
    public mutating func finish() -> [PenSample] {
        guard let pen, count > 0 else { return [] }
        var smoothed: [PenSample] = []
        while !settled { smoothed.append(step(pen)) }
        return smoothed
    }

    /// the line has caught up with the pen
    private var settled: Bool {
        guard let pen else { return true }
        return recent.allSatisfy { $0.point == pen.point && $0.pressure == pen.pressure && $0.tilt == pen.tilt }
    }

    /// moves one tick on with the pen at `reading`, returning the average of the window
    private mutating func step(_ reading: PenSample) -> PenSample {
        clock += Self.tick
        recent.removeFirst()
        recent.append(reading)
        var x: CGFloat = 0, y: CGFloat = 0, pressure: CGFloat = 0, tiltX: CGFloat = 0, tiltY: CGFloat = 0
        for sample in recent {
            x += sample.point.x
            y += sample.point.y
            pressure += sample.pressure
            tiltX += sample.tilt.dx
            tiltY += sample.tilt.dy
        }
        let n = CGFloat(count)
        return PenSample(point: CGPoint(x: x / n, y: y / n), pressure: pressure / n,
                         tilt: CGVector(dx: tiltX / n, dy: tiltY / n), time: clock)
    }
}
