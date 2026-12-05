import AEXML
import Foundation

/// A document's timeline settings, from maindoc's `<animation>` block or `<image>/animation/index.xml`.
public struct Animation: Equatable, Sendable {
    public var framerate: Int
    /// Playback range in frames, inclusive.
    public var range: ClosedRange<Int>
    /// The frame showing when the file was saved.
    public var currentTime: Int

    public init(framerate: Int, range: ClosedRange<Int>, currentTime: Int) {
        self.framerate = framerate
        self.range = range
        self.currentTime = currentTime
    }

    /// Krita's settings for a new document
    public static let kritaDefault = Animation(framerate: 24, range: 0...100, currentTime: 0)

    /// nil when `element` has none of the three settings
    init?(_ element: AEXMLElement) {
        let framerate = element["framerate"].attributes["value"].flatMap(Int.init)
        let from = element["range"].attributes["from"].flatMap(Int.init)
        let to = element["range"].attributes["to"].flatMap(Int.init)
        let current = element["currentTime"].attributes["value"].flatMap(Int.init)
        guard framerate != nil || from != nil || current != nil else { return nil }
        let fallback = Self.kritaDefault
        let start = from ?? fallback.range.lowerBound
        self.init(framerate: framerate ?? fallback.framerate,
                  range: start...max(start, to ?? fallback.range.upperBound),
                  currentTime: current ?? fallback.currentTime)
    }
}

extension Layer {
    /// One keyframe on a layer's content channel.
    public struct Keyframe: Equatable, Sendable {
        public var time: Int
        /// Entry under `<image>/layers/` holding this keyframe's pixels. Cloned keyframes share one.
        public var frame: String
        public var colorLabel: ColorLabel
        /// Offset of this keyframe's pixel data from the image origin; replaces the layer's own `x`/`y`.
        public var x: Int
        public var y: Int

        public init(time: Int, frame: String, colorLabel: ColorLabel = .none, x: Int = 0, y: Int = 0) {
            self.time = time
            self.frame = frame
            self.colorLabel = colorLabel
            self.x = x
            self.y = y
        }
    }
}

extension [Layer.Keyframe] {
    /// The keyframe showing at `time`: the last one at or before it, since each holds until the next.
    /// nil before the first keyframe, where Krita shows nothing.
    public func active(at time: Int) -> Layer.Keyframe? {
        last { $0.time <= time }
    }

    /// The `content` channel of a `.keyframes.xml` document, sorted by time.
    /// The opacity and transform channels aren't read.
    init(keyframesXML data: Data) throws {
        let doc = try AEXMLDocument(xml: data)
        // Krita matches these names case-insensitively
        let content = doc.root.children.first {
            $0.name.lowercased() == "channel" && $0.attributes["name"] == "content"
        }
        self = (content?.children ?? []).compactMap { el in
            guard el.name.lowercased() == "keyframe",
                  let time = el.attributes["time"].flatMap(Int.init),
                  let frame = el.attributes["frame"]
            else { return nil }
            let offset = el["offset"].attributes
            return Layer.Keyframe(
                time: time, frame: frame,
                colorLabel: el.attributes["color-label"].flatMap(Int.init)
                    .flatMap(Layer.ColorLabel.init(rawValue:)) ?? .none,
                x: offset["x"].flatMap(Int.init) ?? 0,
                y: offset["y"].flatMap(Int.init) ?? 0)
        }
        .sorted { $0.time < $1.time }
    }
}
