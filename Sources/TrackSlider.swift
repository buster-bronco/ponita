import SwiftUI
import UIKit

/// system slider that takes a touch anywhere on its track
struct TrackSlider: UIViewRepresentable {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let label: String
    /// spoken in place of the percentage
    let valueText: String
    /// true when a touch starts, false when it ends
    var onEditingChanged: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> SliderTouchArea { SliderTouchArea() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView area: SliderTouchArea, context: Context) -> CGSize? {
        let fit = area.slider.sizeThatFits(.zero)
        return CGSize(width: proposal.width ?? fit.width, height: fit.height)
    }

    func updateUIView(_ area: SliderTouchArea, context: Context) {
        area.onChange = { value = CGFloat($0) }
        area.onEditing = onEditingChanged
        let slider = area.slider
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        if slider.value != Float(value) { slider.value = Float(value) }
        slider.isEnabled = context.environment.isEnabled
        slider.accessibilityLabel = label
        slider.accessibilityValue = valueText
    }

    static func dismantleUIView(_ area: SliderTouchArea, coordinator: ()) {
        // removed mid-drag
        area.setEditing(false)
    }
}

/// draws a `UISlider` and tracks touches itself
final class SliderTouchArea: UIView {
    let slider = UISlider()
    var onChange: (Float) -> Void = { _ in }
    var onEditing: (Bool) -> Void = { _ in }
    private var isEditing = false
    /// value before the touch, put back when the touch is cancelled
    private var before: Float = 0
    /// finger's offset from the thumb centre, for a touch that began on the thumb
    private var grab: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        slider.frame = bounds
        slider.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // VoiceOver adjustments
        slider.addTarget(self, action: #selector(adjusted), for: .valueChanged)
        addSubview(slider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setEditing(_ editing: Bool) {
        guard editing != isEditing else { return }
        isEditing = editing
        onEditing(editing)
    }

    @objc private func adjusted() {
        setEditing(true)
        onChange(slider.value)
        setEditing(false)
    }

    private func thumb(at value: Float) -> CGRect {
        slider.thumbRect(forBounds: slider.bounds, trackRect: slider.trackRect(forBounds: slider.bounds), value: value)
    }

    private func move(to touch: UITouch) {
        // thumb centre at either end of its travel
        let low = thumb(at: slider.minimumValue).midX
        let high = thumb(at: slider.maximumValue).midX
        let fraction = Float(min(max((touch.location(in: slider).x - grab - low) / (high - low), 0), 1))
        slider.value = slider.minimumValue + fraction * (slider.maximumValue - slider.minimumValue)
        onChange(slider.value)
    }

    // takes every touch in place of the slider
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        self.point(inside: point, with: event) ? self : nil
    }

    // no pan or scroll starts while a touch is down
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        !isEditing
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard slider.isEnabled, let touch = touches.first else { return }
        before = slider.value
        // the edit opens on the value from before the touch
        setEditing(true)
        let point = touch.location(in: slider)
        let thumb = thumb(at: slider.value)
        if thumb.contains(point) {
            grab = point.x - thumb.midX
        } else {
            grab = 0
            move(to: touch)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEditing, let touch = touches.first else { return }
        move(to: touch)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        setEditing(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isEditing, slider.value != before {
            slider.value = before
            onChange(before)
        }
        setEditing(false)
    }
}
