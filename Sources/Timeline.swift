import SwiftUI
import KraKit

/// the document's frames as one row merging every layer's keyframes
/// dragging along it scrubs; play loops the playback range
struct FramesPanel: View {
    @Environment(Document.self) private var document
    /// lives with the popover, so dismissing it stops playback
    @State private var playing = false
    private enum Setting { case framerate, frameCount }
    /// the setting being typed; nil shows both as text
    @State private var draft: (setting: Setting, text: String)?
    @FocusState private var focused: Setting?
    /// a short notice over the bottom of the panel
    @State private var toast: String?
    @State private var scroll = ScrollPosition()
    @State private var viewWidth: CGFloat = 0

    static let cellWidth: CGFloat = 18
    static let rowHeight: CGFloat = 36
    /// the empty state fills the header and row's height so the popover keeps its size
    private static let headerHeight: CGFloat = 34
    private static let inset: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let animation = document.stack.animation {
                // only the selection gates it, so it doesn't blink as the playhead crosses keyframes
                // a frame already holding a keyframe stays as it is
                let keyTarget = document.selection.flatMap {
                    document.stack.layers.paintableIDs.contains($0) ? $0 : nil
                }
                HStack(alignment: .firstTextBaseline) {
                    Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                        playing.toggle()
                    }
                    .labelStyle(.iconOnly)
                    Text("Frame \(document.time)")
                        .font(.headline)
                        .monospacedDigit()
                    setting(.framerate, value: animation.framerate, unit: "fps", label: "Frame Rate")
                    setting(.frameCount, value: animation.range.count,
                            unit: animation.range.count == 1 ? "frame" : "frames", label: "Frame Count")
                    Spacer()
                    Button("Add Frame", systemImage: "plus.square") {
                        guard let keyTarget else { return }
                        playing = false
                        document.edit("Add Frame") {
                            document.stack.addKeyframe(on: keyTarget, at: document.time, copying: false)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(keyTarget == nil)
                }
                // a field being edited is taller than the text it replaces
                .frame(height: Self.headerHeight)
                .padding(.horizontal)

                let keys = document.stack.keyframeTimes
                let start = animation.range.lowerBound
                // keyframes past the playback range still show, dimmed
                let frames = start...max(animation.range.upperBound, keys.max() ?? start)
                let firstKey = keys.min()

                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(frames, id: \.self) { t in
                            KeyCell(isKey: keys.contains(t), held: firstKey.map { t > $0 } ?? false,
                                    isFirstKey: t == firstKey, isCurrent: t == document.time,
                                    isSecond: (t - start) % max(animation.framerate, 1) == 0)
                                .opacity(animation.range.contains(t) ? 1 : 0.4)
                                .id(t)
                        }
                    }
                    .scrollTargetLayout()
                    .contentShape(Rectangle())
                    // minimum distance 0 so a tap seeks too, and it wins over the scroll view's pan
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("frames"))
                        .onChanged { value in
                            playing = false
                            scrub(to: value.location.x, in: frames)
                        })
                    .padding(.horizontal, Self.inset)
                }
                .coordinateSpace(.named("frames"))
                .scrollPosition($scroll)
                .onScrollGeometryChange(for: CGFloat.self, of: \.containerSize.width) { viewWidth = $1 }
                .onAppear { scroll.scrollTo(id: document.time, anchor: .center) }
                .onChange(of: document.time) {
                    if playing { scroll.scrollTo(id: document.time, anchor: .center) }
                }
                .accessibilityElement()
                .accessibilityLabel("Timeline")
                .accessibilityValue("Frame \(document.time)")
                .accessibilityAdjustableAction { direction in
                    playing = false
                    switch direction {
                    case .increment: seek(document.time + 1, in: frames)
                    case .decrement: seek(document.time - 1, in: frames)
                    @unknown default: break
                    }
                }
            } else {
                Button("Start Timeline", systemImage: "film.stack") {
                    document.edit("Start Timeline") {
                        // a second at 24 fps
                        document.stack.animation = KraKit.Animation(framerate: 24, range: 0...23, currentTime: 0)
                    }
                    document.time = 0
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .frame(height: Self.headerHeight + 8 + Self.rowHeight)
            }
        }
        .padding(.vertical)
        .tint(.primary)
        .overlay(alignment: .bottom) {
            if let toast {
                Label(toast, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 6)
                    .transition(.opacity)
                    .onTapGesture { self.toast = nil }
            }
        }
        .animation(.default, value: toast)
        .task(id: toast) {
            guard let toast else { return }
            AccessibilityNotification.Announcement(toast).post()
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self.toast = nil
        }
        .task(id: playing) {
            guard playing, let animation = document.stack.animation else { return }
            let range = animation.range
            let clock = ContinuousClock()
            let step = Duration.seconds(1) / max(animation.framerate, 1)
            var deadline = clock.now
            if !range.contains(document.time) { document.time = range.lowerBound }
            while !Task.isCancelled {
                // fixed deadline
                deadline += step
                do { try await clock.sleep(until: deadline) } catch { return }
                document.time = document.time < range.upperBound ? document.time + 1 : range.lowerBound
            }
        }
    }

    /// `x` is across the visible row. a row wider than the view works as a slider over every
    /// frame, scrolling so the chosen frame sits under the finger
    private func scrub(to x: CGFloat, in frames: ClosedRange<Int>) {
        let count = CGFloat(frames.count)
        let contentWidth = count * Self.cellWidth + 2 * Self.inset
        guard contentWidth > viewWidth else {
            seek(Int(((x - Self.inset) / Self.cellWidth).rounded(.down)) + frames.lowerBound, in: frames)
            return
        }
        // centres of the first and last frame when scrolled to either end
        let end = Self.inset + Self.cellWidth / 2
        let fraction = min(max((x - end) / (viewWidth - 2 * end), 0), 1)
        scroll.scrollTo(x: fraction * (contentWidth - viewWidth))
        seek(frames.lowerBound + Int((fraction * (count - 1)).rounded()), in: frames)
    }

    /// a number shown as a button, typed into once tapped
    @ViewBuilder
    private func setting(_ setting: Setting, value: Int, unit: String, label: String) -> some View {
        if draft?.setting == setting {
            TextField(label, text: Binding { draft?.text ?? "" } set: { draft?.text = $0 })
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
                .focused($focused, equals: setting)
                .onAppear { focused = setting }
                .onSubmit { commit(setting) }
                .onChange(of: focused) { if focused != setting { commit(setting) } }
                .onDisappear { commit(setting) }
        } else {
            Button("\(value) \(unit)") {
                playing = false
                if let draft { commit(draft.setting) }
                draft = (setting, String(value))
            }
            .buttonStyle(.borderless)
            .monospacedDigit()
            .accessibilityLabel(label)
            .accessibilityValue(String(value))
        }
    }

    /// frame rates are clamped to 1...120, counts to 1...9999
    /// a count is the playback range's length from its start
    private func commit(_ setting: Setting) {
        guard let draft, draft.setting == setting else { return }
        self.draft = nil
        guard let typed = Int(draft.text), let animation = document.stack.animation else { return }
        switch setting {
        case .framerate:
            let fps = min(max(typed, 1), 120)
            if fps != animation.framerate {
                document.edit("Frame Rate") { document.stack.animation?.framerate = fps }
            }
        case .frameCount:
            let count = min(max(typed, 1), 9999)
            guard count != animation.range.count else { return }
            let start = animation.range.lowerBound
            let end = start + count - 1
            document.edit("Frame Count") { document.stack.animation?.range = start...end }
            let keys = document.stack.keyframeTimes
            let outside = keys.filter { $0 > end }.count
            if outside > 0 {
                toast = outside == 1 ? "1 keyframe past the end won't play"
                    : "\(outside) keyframes past the end won't play"
            }
            // keep the playhead on the row, which reaches the last keyframe
            let last = max(end, keys.max() ?? end)
            if document.time > last { document.time = end }
        }
    }

    private func seek(_ time: Int, in frames: ClosedRange<Int>) {
        let clamped = min(max(time, frames.lowerBound), frames.upperBound)
        if clamped != document.time { document.time = clamped }
    }
}

/// a tick on every frame, taller on each second from the range start
/// a dot on a keyframe, a bar where the last keyframe holds
private struct KeyCell: View {
    let isKey: Bool
    let held: Bool
    let isFirstKey: Bool
    let isCurrent: Bool
    let isSecond: Bool

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.secondary)
                .frame(width: 1, height: isSecond ? 9 : 5)
                .frame(maxHeight: .infinity, alignment: .bottom)
            if held || isFirstKey {
                Rectangle()
                    .fill(.secondary.opacity(0.35))
                    .frame(height: 6)
                    // the first keyframe's bar starts at its dot
                    .padding(.leading, isFirstKey ? FramesPanel.cellWidth / 2 : 0)
            }
            if isKey {
                Circle()
                    .fill(.primary)
                    .frame(width: 9, height: 9)
            }
        }
        .frame(width: FramesPanel.cellWidth, height: FramesPanel.rowHeight)
        .background {
            if isCurrent {
                Color.primary.opacity(0.12)
                    .overlay(alignment: .top) {
                        Rectangle().fill(.primary).frame(height: 2)
                    }
            }
        }
    }
}

