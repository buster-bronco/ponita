import BrushKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tracks one pencil touch, buffering coalesced samples with pressure.
/// In the Simulator it also accepts mouse/finger touches (pressure 1) so strokes can be tested.
final class StrokeRecognizer: UIGestureRecognizer {
    /// 0…1, read when a stroke begins
    var smoothing: CGFloat = 0

    private var tracked: UITouch?
    /// smoothed, in window coordinates
    private var pending: [PenSample] = []
    private var stabilizer = Stabilizer(amount: 0)
    /// runs while a smoothed stroke is down
    private var link: CADisplayLink?
    /// a touch arrived since the last frame
    private var touched = false
    /// how far behind the clock touch readings arrive
    private var latency: TimeInterval = 0

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        #if targetEnvironment(simulator)
        let types: [UITouch.TouchType] = [.pencil, .direct]
        #else
        let types: [UITouch.TouchType] = [.pencil]
        #endif
        allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
    }

    /// Samples gathered since the last call.
    func takeSamples() -> [PenSample] {
        defer { pending.removeAll(keepingCapacity: true) }
        return pending
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil else {
            touches.forEach { ignore($0, for: event) }
            return
        }
        // Multi-touch is navigation (only reachable in the Simulator).
        guard touches.count == 1, let touch = touches.first else {
            state = .failed
            return
        }
        tracked = touch
        stabilizer = Stabilizer(amount: smoothing)
        if smoothing > 0 {
            link = CADisplayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
        append(touch, event)
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        append(tracked, event)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        append(tracked, event)
        pending += stabilizer.finish()
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        state = .cancelled
    }

    override func reset() {
        super.reset()
        tracked = nil
        pending.removeAll()
        link?.invalidate()
        link = nil
    }

    /// keeps the smoothed line catching up while the pen rests
    @objc private func frame() {
        defer { touched = false }
        guard tracked != nil, !touched else { return }
        let caughtUp = stabilizer.advance(to: CACurrentMediaTime() - latency)
        guard !caughtUp.isEmpty else { return }
        pending += caughtUp
        state = .changed
    }

    private func append(_ touch: UITouch, _ event: UIEvent) {
        let touches = event.coalescedTouches(for: touch) ?? [touch]
        for t in touches {
            let pressure = t.maximumPossibleForce > 0 ? t.force / t.maximumPossibleForce : 1
            let lean = (.pi / 2 - t.altitudeAngle) * 180 / .pi
            let azimuth = t.azimuthAngle(in: nil)
            pending += stabilizer.feed(PenSample(point: t.preciseLocation(in: nil), pressure: min(max(pressure, 0), 1),
                                                 tilt: CGVector(dx: lean * cos(azimuth), dy: lean * sin(azimuth)),
                                                 time: t.timestamp))
        }
        touched = true
        latency = CACurrentMediaTime() - touch.timestamp
    }
}

/// Pencil strokes for SwiftUI. Attach it before any rotation/scale/offset effects:
/// points are converted into the view's untransformed local space, then to image pixels.
struct StrokeGesture: UIGestureRecognizerRepresentable {
    /// Maps a point in the attached view's local space to image pixels.
    var toPixels: (CGPoint) -> CGPoint
    /// 0…1; 0 follows the pen exactly
    var smoothing: CGFloat = 0
    var onBegin: (StrokeSample) -> Void
    var onExtend: ([StrokeSample]) -> Void
    var onEnd: () -> Void

    func makeUIGestureRecognizer(context: Context) -> StrokeRecognizer {
        StrokeRecognizer()
    }

    func updateUIGestureRecognizer(_ recognizer: StrokeRecognizer, context: Context) {
        recognizer.smoothing = smoothing
    }

    func handleUIGestureRecognizerAction(_ recognizer: StrokeRecognizer, context: Context) {
        let samples = recognizer.takeSamples().map {
            StrokeSample(point: toPixels(context.converter.convert(globalPoint: $0.point, to: .local)),
                         pressure: $0.pressure, tilt: $0.tilt)
        }
        switch recognizer.state {
        case .began:
            guard let first = samples.first else { return }
            onBegin(first)
            onExtend(Array(samples.dropFirst()))
        case .changed:
            onExtend(samples)
        case .ended:
            onExtend(samples)
            onEnd()
        case .cancelled, .failed:
            onEnd()
        default:
            break
        }
    }
}

// Navigation gestures report incremental changes (each callback is the change since the
// last one) so pan, pinch and rotate can all apply straight to one `ViewTransform`.
// Fingers only: the pencil never navigates.

private let fingerTouches = [NSNumber(value: UITouch.TouchType.direct.rawValue)]

/// Lets the navigation gestures run together.
final class SimultaneousDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Finger pan; reports the movement since the last report.
/// In the Simulator it needs two touches (Shift-Option-drag) so mouse drags can draw.
struct FingerPanGesture: UIGestureRecognizerRepresentable {
    var onChange: (CGSize) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> SimultaneousDelegate {
        SimultaneousDelegate()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedTouchTypes = fingerTouches
        #if targetEnvironment(simulator)
        pan.minimumNumberOfTouches = 2
        #endif
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let t = recognizer.translation(in: nil)
        recognizer.setTranslation(.zero, in: nil)
        onChange(CGSize(width: t.x, height: t.y))
    }
}

/// Finger pinch; reports the scale factor since the last report and the
/// fingers' centroid in the attached view's local space.
struct FingerPinchGesture: UIGestureRecognizerRepresentable {
    var onChange: (_ factor: CGFloat, _ location: CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> SimultaneousDelegate {
        SimultaneousDelegate()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.allowedTouchTypes = fingerTouches
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let factor = recognizer.scale
        recognizer.scale = 1
        onChange(factor, context.converter.location(in: .local))
    }
}

/// Finger rotation; reports the rotation since the last report (clockwise positive)
/// and the fingers' centroid in the attached view's local space.
struct FingerRotateGesture: UIGestureRecognizerRepresentable {
    var onChange: (_ delta: Angle, _ location: CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> SimultaneousDelegate {
        SimultaneousDelegate()
    }

    func makeUIGestureRecognizer(context: Context) -> UIRotationGestureRecognizer {
        let rotate = UIRotationGestureRecognizer()
        rotate.allowedTouchTypes = fingerTouches
        rotate.delegate = context.coordinator
        return rotate
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIRotationGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let delta = recognizer.rotation
        recognizer.rotation = 0
        onChange(.radians(delta), context.converter.location(in: .local))
    }
}
