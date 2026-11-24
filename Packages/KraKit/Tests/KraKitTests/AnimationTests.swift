import CoreGraphics
import Foundation
import Testing
@testable import KraKit

private let examples = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "examples/kra")

@Test func readsAnimationSettings() throws {
    let doc = try KraArchive(url: examples.appending(path: "bounce-single.kra")).document()
    #expect(doc.animation == Animation(framerate: 24, range: 0...23, currentTime: 0))
}

@Test func readsKeyframesOnAnimatedLayersOnly() throws {
    let group = try #require(try KraArchive(url: examples.appending(path: "bounce-group.kra")).layers().first)
    let tint = try #require(group.children?.first), ball = try #require(group.children?.last)
    #expect(group.keyframes == nil && tint.keyframes == nil)
    #expect(ball.keyframes?.map(\.time) == Array(stride(from: 0, to: 24, by: 2)))
}

@Test func keyframeHoldsUntilTheNext() {
    let keyframes = [Layer.Keyframe(time: 3, frame: "a"), Layer.Keyframe(time: 5, frame: "b")]
    #expect(keyframes.active(at: 2) == nil)
    #expect(keyframes.active(at: 4)?.frame == "a")
    #expect(keyframes.active(at: 9)?.frame == "b")
}

@Test func decodesEachKeyframesOwnPixels() throws {
    let kra = try KraArchive(url: examples.appending(path: "bounce-single.kra"))
    let doc = try kra.document()
    let ball = try #require(doc.layers.first)
    let keyframes = try #require(ball.keyframes)
    let first = try kra.image(of: ball, in: doc, keyframe: keyframes[0])
    let bounce = try kra.image(of: ball, in: doc, keyframe: try #require(keyframes.active(at: 12)))
    #expect(first.dataProvider?.data != bounce.dataProvider?.data)
}
