import SwiftUI
import KraKit

/// the document's frames as one row merging every layer's keyframes
/// dragging the ruler scrubs; tapping a frame jumps to it
/// play loops the playback range
struct FramesPanel: View {
    @Environment(Document.self) private var document
    /// lives with the popover, so dismissing it stops playback
    @State private var playing = false

    static let cellWidth: CGFloat = 18

    var body: some View {
        let animation = document.stack.animation
        let keys = document.stack.keyframeTimes
        let start = animation.range.lowerBound
        // keyframes past the playback range still show, dimmed
        let frames = start...max(animation.range.upperBound, keys.max() ?? start)
        let firstKey = keys.min()

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
                    playing.toggle()
                }
                .labelStyle(.iconOnly)
                .disabled(keys.isEmpty)
                Text("Frame \(document.time)")
                    .font(.headline)
                    .monospacedDigit()
                Text("\(animation.framerate) fps")
                    .foregroundStyle(.secondary)
                Spacer()
                if keys.isEmpty {
                    Text("No keyframes")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(frames, id: \.self) { t in
                                RulerCell(time: t, isCurrent: t == document.time)
                            }
                        }
                        // minimum distance 0 so it wins over the scroll view's pan
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            playing = false
                            seek(Int(value.location.x / Self.cellWidth) + start, in: frames)
                        })
                        HStack(spacing: 0) {
                            ForEach(frames, id: \.self) { t in
                                KeyCell(isKey: keys.contains(t), held: firstKey.map { t > $0 } ?? false,
                                        isFirstKey: t == firstKey, isCurrent: t == document.time)
                                    .opacity(animation.range.contains(t) ? 1 : 0.4)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        playing = false
                                        document.time = t
                                    }
                                    .id(t)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .onAppear { proxy.scrollTo(document.time, anchor: .center) }
                .onChange(of: document.time) {
                    if playing { proxy.scrollTo(document.time, anchor: .center) }
                }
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
        }
        .padding(.vertical)
        .task(id: playing) {
            guard playing else { return }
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

    private func seek(_ time: Int, in frames: ClosedRange<Int>) {
        let clamped = min(max(time, frames.lowerBound), frames.upperBound)
        if clamped != document.time { document.time = clamped }
    }
}

/// frame number every 5 frames, a tick between
private struct RulerCell: View {
    let time: Int
    let isCurrent: Bool

    var body: some View {
        let labelled = time.isMultiple(of: 5)
        Rectangle()
            .fill(.secondary)
            .frame(width: 1, height: labelled ? 8 : 4)
            .frame(width: FramesPanel.cellWidth, height: 22, alignment: .bottomLeading)
            .overlay(alignment: .topLeading) {
                if labelled {
                    // spills into the next cells, which have no label
                    Text("\(time)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .background(isCurrent ? Color.accentColor.opacity(0.3) : .clear)
    }
}

/// a dot on a keyframe, a bar where the last keyframe holds
private struct KeyCell: View {
    let isKey: Bool
    let held: Bool
    let isFirstKey: Bool
    let isCurrent: Bool

    var body: some View {
        ZStack {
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
        .frame(width: FramesPanel.cellWidth, height: 30)
        .background(isCurrent ? Color.accentColor.opacity(0.3) : .clear)
    }
}
