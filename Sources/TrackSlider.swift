import SwiftUI
import UIKit

/// slider that takes a touch anywhere on its track
struct TrackSlider: UIViewRepresentable {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    let label: String
    /// spoken in place of the percentage
    let valueText: String
    /// vertical runs bottom to top
    var axis = Axis.horizontal
    /// true when a touch starts, false when it ends
    var onEditingChanged: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> SliderTouchArea { SliderTouchArea() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView area: SliderTouchArea, context: Context) -> CGSize? {
        switch axis {
        case .horizontal: CGSize(width: proposal.width ?? 120, height: SliderTouchArea.height)
        case .vertical: CGSize(width: SliderTouchArea.height, height: proposal.height ?? 160)
        }
    }

    func updateUIView(_ area: SliderTouchArea, context: Context) {
        area.onChange = { value = CGFloat($0) }
        area.onEditing = onEditingChanged
        area.vertical = axis == .vertical
        area.range = Float(range.lowerBound)...Float(range.upperBound)
        if area.value != Float(value) { area.value = Float(value) }
        area.isEnabled = context.environment.isEnabled
        area.accessibilityLabel = label
        area.accessibilityValue = valueText
    }

    static func dismantleUIView(_ area: SliderTouchArea, coordinator: ()) {
        // removed mid-drag
        area.setEditing(false)
    }
}

/// draws a flat track and thumb and tracks touches itself
final class SliderTouchArea: UIView {
    /// thickness across the track
    static let height: CGFloat = 32
    private static let thumbSize: CGFloat = 22
    private static let trackHeight: CGFloat = 4
    /// vertical thumb: a wide tab
    private static let tab = CGSize(width: 30, height: 16)
    private static let railWidth: CGFloat = 6

    var onChange: (Float) -> Void = { _ in }
    var onEditing: (Bool) -> Void = { _ in }
    var range: ClosedRange<Float> = 0...1 { didSet { setNeedsLayout() } }
    var value: Float = 0 { didSet { setNeedsLayout() } }
    var vertical = false { didSet { setNeedsLayout() } }
    var isEnabled = true { didSet { alpha = isEnabled ? 1 : 0.4 } }
    private var isEditing = false
    /// value before the touch, put back when the touch is cancelled
    private var before: Float = 0
    /// finger's offset from the thumb centre, for a touch that began on the thumb
    private var grab: CGFloat = 0

    private let track = CALayer()
    private let filled = CALayer()
    private let thumb = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        for layer in [track, filled, thumb] { self.layer.addSublayer(layer) }
        thumb.shadowOpacity = 0.25
        thumb.shadowRadius = 2
        thumb.shadowOffset = CGSize(width: 0, height: 1)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (area: SliderTouchArea, _) in
            area.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setEditing(_ editing: Bool) {
        guard editing != isEditing else { return }
        isEditing = editing
        onEditing(editing)
    }

    /// thumb size along the track
    private var thumbLength: CGFloat { vertical ? Self.tab.height : Self.thumbSize }

    /// distance along the track: rightward, or upward when vertical
    private func along(_ point: CGPoint) -> CGFloat {
        vertical ? bounds.height - point.y : point.x
    }

    /// thumb centre's travel, inset so the thumb stays inside the bounds
    private var travel: ClosedRange<CGFloat> {
        let inset = thumbLength / 2
        let length = vertical ? bounds.height : bounds.width
        return inset...max(inset, length - inset)
    }

    /// a rect given along and across the track
    private func rect(from start: CGFloat, length: CGFloat, thickness: CGFloat) -> CGRect {
        vertical
            ? CGRect(x: bounds.midX - thickness / 2, y: bounds.height - start - length, width: thickness, height: length)
            : CGRect(x: start, y: bounds.midY - thickness / 2, width: length, height: thickness)
    }

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? CGFloat(min(max((value - range.lowerBound) / span, 0), 1)) : 0
    }

    private var thumbCenter: CGFloat {
        travel.lowerBound + fraction * (travel.upperBound - travel.lowerBound)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let line = vertical ? Self.railWidth : Self.trackHeight
        track.frame = rect(from: travel.lowerBound, length: travel.upperBound - travel.lowerBound, thickness: line)
        track.cornerRadius = line / 2
        track.backgroundColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
        filled.frame = rect(from: travel.lowerBound, length: thumbCenter - travel.lowerBound, thickness: line)
        filled.cornerRadius = line / 2
        filled.backgroundColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
        let across = vertical ? Self.tab.width : Self.thumbSize
        thumb.frame = rect(from: thumbCenter - thumbLength / 2, length: thumbLength, thickness: across)
        thumb.cornerRadius = vertical ? 5 : across / 2
        thumb.backgroundColor = UIColor.white.cgColor
        thumb.borderWidth = 0.5
        thumb.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    private func set(_ newValue: Float) {
        value = min(max(newValue, range.lowerBound), range.upperBound)
        onChange(value)
    }

    // VoiceOver adjustments, a tenth of the range each
    override func accessibilityIncrement() { adjust(by: 0.1) }
    override func accessibilityDecrement() { adjust(by: -0.1) }

    private func adjust(by step: Float) {
        guard isEnabled else { return }
        setEditing(true)
        set(value + step * (range.upperBound - range.lowerBound))
        setEditing(false)
    }

    private func move(to touch: UITouch) {
        let span = travel.upperBound - travel.lowerBound
        guard span > 0 else { return }
        let fraction = Float(min(max((along(touch.location(in: self)) - grab - travel.lowerBound) / span, 0), 1))
        set(range.lowerBound + fraction * (range.upperBound - range.lowerBound))
    }

    // no pan or scroll starts while a touch is down
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        !isEditing
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, let touch = touches.first else { return }
        before = value
        // the edit opens on the value from before the touch
        setEditing(true)
        let x = along(touch.location(in: self))
        if abs(x - thumbCenter) <= thumbLength / 2 {
            grab = x - thumbCenter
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
        if isEditing, value != before { set(before) }
        setEditing(false)
    }
}
