import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tracks one pencil touch, buffering coalesced samples with pressure.
/// In the Simulator it also accepts mouse/finger touches (pressure 1) so strokes can be tested.
final class StrokeRecognizer: UIGestureRecognizer {
    struct RawSample {
        /// Window coordinates.
        var location: CGPoint
        var pressure: CGFloat
    }

    private var tracked: UITouch?
    private var pending: [RawSample] = []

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
    func takeSamples() -> [RawSample] {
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
    }

    private func append(_ touch: UITouch, _ event: UIEvent) {
        let touches = event.coalescedTouches(for: touch) ?? [touch]
        for t in touches {
            let pressure = t.maximumPossibleForce > 0 ? t.force / t.maximumPossibleForce : 1
            pending.append(RawSample(location: t.location(in: nil), pressure: min(max(pressure, 0), 1)))
        }
    }
}

/// Pencil strokes for SwiftUI. Attach it before any rotation/scale/offset effects:
/// points are converted into the view's untransformed local space, then to image pixels.
struct StrokeGesture: UIGestureRecognizerRepresentable {
    /// Maps a point in the attached view's local space to image pixels.
    var toPixels: (CGPoint) -> CGPoint
    var onBegin: (StrokeSample) -> Void
    var onExtend: ([StrokeSample]) -> Void
    var onEnd: () -> Void

    func makeUIGestureRecognizer(context: Context) -> StrokeRecognizer {
        StrokeRecognizer()
    }

    func handleUIGestureRecognizerAction(_ recognizer: StrokeRecognizer, context: Context) {
        let samples = recognizer.takeSamples().map {
            StrokeSample(point: toPixels(context.converter.convert(globalPoint: $0.location, to: .local)),
                         pressure: $0.pressure)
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

/// One-finger pan that ignores the pencil, so drawing never moves the canvas.
/// In the Simulator it needs two touches (Shift-Option-drag) so mouse drags can draw.
struct FingerPanGesture: UIGestureRecognizerRepresentable {
    var onChange: (CGSize) -> Void
    var onEnd: (CGSize) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        #if targetEnvironment(simulator)
        pan.minimumNumberOfTouches = 2
        #endif
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let t = context.converter.translation(in: .global) ?? .zero
        let translation = CGSize(width: t.x, height: t.y)
        switch recognizer.state {
        case .began, .changed:
            onChange(translation)
        case .ended:
            onEnd(translation)
        case .cancelled, .failed:
            onChange(.zero)
        default:
            break
        }
    }

    /// Lets panning run alongside pinch and rotate.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
