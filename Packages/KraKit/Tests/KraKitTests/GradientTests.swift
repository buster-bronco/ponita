import Foundation
import Testing
@testable import KraKit

private let sample = KritaGradient(name: "Sample", stops: [
    .init(offset: 0, color: .black, kind: .foreground),
    .init(offset: 0.5, color: .init(red: 1, green: 0, blue: 0, alpha: 0.5)),
    .init(offset: 1, color: .clear, kind: .background),
])

@Test func svgRoundTrips() throws {
    #expect(try KritaGradient(svg: sample.svg) == sample)
}

@Test func embeddedRoundTrips() throws {
    #expect(try KritaGradient(embedded: sample.embedded) == sample)
}

@Test func readsKritaStyledStops() throws {
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg"><defs><linearGradient id="Styled">
    <stop offset="0%" style="stop-color:#fff;stop-opacity:1"/>
    <stop offset="100%" style="stop-color:rgb(0,0,0);stop-opacity:0"/>
    </linearGradient></defs></svg>
    """
    let gradient = try KritaGradient(svg: Data(svg.utf8))
    #expect(gradient.name == "Styled")
    #expect(gradient.stops.map(\.offset) == [0, 1])
    #expect(gradient.stops[1].color.alpha == 0)
}

@Test func bakingTurnsForegroundAndBackgroundIntoColors() {
    let red = KritaGradient.RGBA(red: 1, green: 0, blue: 0)
    let blue = KritaGradient.RGBA(red: 0, green: 0, blue: 1)
    let baked = sample.baked(foreground: red, background: blue)
    #expect(baked.stops.allSatisfy { $0.kind == .color })
    #expect(baked.stops.map(\.color) == [red, sample.stops[1].color, blue])
}

@Test func offsetsNeverDecrease() throws {
    var shuffled = sample
    shuffled.stops[1].offset = -1
    #expect(try KritaGradient(svg: shuffled.svg).stops.map(\.offset) == [0, 0, 1])
}

@Test func rejectsTooFewStopsAndNonGradients() {
    let single = KritaGradient(name: "One", stops: [sample.stops[0]])
    #expect(throws: KritaGradient.ReadError.tooFewStops) { try KritaGradient(svg: single.svg) }
    #expect(throws: KritaGradient.ReadError.notAGradient) { try KritaGradient(svg: Data("<svg/>".utf8)) }
    #expect(throws: KritaGradient.ReadError.notAGradient) {
        try KritaGradient(embedded: #"<gradient name="S" type="segment"/>"#)
    }
}
