import Foundation
import Testing
@testable import KraKit

private let brushes = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Resources/Brushes")
private let essentials = brushes.appending(path: "Essential_Brushes.bundle")
private let kritaDefaults = brushes.appending(path: "Krita_4_Default_Resources.bundle")

private func preset(_ file: String) throws -> (KritaPreset, KritaBundle) {
    let bundle = try KritaBundle(url: essentials)
    return (try bundle.preset(at: "paintoppresets/\(file).kpp"), bundle)
}

// MARK: Bundle

@Test func listsBundlePresets() throws {
    let bundle = try KritaBundle(url: essentials)
    #expect(bundle.presetPaths == [
        "paintoppresets/MainStay.kpp",
        "paintoppresets/Round mixing brush.kpp",
        "paintoppresets/k) Blender Basic.kpp",
    ])
}

@Test func readsFavoritesTagFromManifest() throws {
    let bundle = try KritaBundle(url: kritaDefaults)
    #expect(bundle.presetPaths.count == 117)
    let favorites = bundle.presetPaths.filter { bundle.tags(at: $0).contains(KritaBundle.favoritesTag) }
    #expect(favorites.count == 12)
    #expect(favorites.first == "paintoppresets/a)_Eraser_Small.kpp")
    #expect(bundle.tags(at: "paintoppresets/k)_Blender_Basic.kpp") == [KritaBundle.favoritesTag, "Digital", "Sketch"])
    // Every favourite parses.
    for path in favorites { _ = try bundle.preset(at: path) }
}

@Test func rejectsKraAsBundle() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).bundle")
    try Data("not a zip".utf8).write(to: url)
    #expect(throws: KraArchive.OpenError.notAZipFile) { try KritaBundle(url: url) }
}

// MARK: Presets from the pack

@Test func readsMainStay() throws {
    let (p, _) = try preset("MainStay")
    #expect(p.name == "MainStay")
    #expect(p.paintop == "paintbrush")
    #expect(p.version == "5.0")
    #expect(p.string("CompositeOp") == "normal")

    let tip = try #require(p.brushTip)
    #expect(tip.spacing == 0.2)
    guard case .auto(let mask) = tip.shape else { Issue.record("not an auto tip"); return }
    #expect(mask.falloff == "gauss")
    #expect(mask.diameter == 40)
    #expect(mask.horizontalFade == 1)

    let size = try #require(p.curveOption("Size"))
    #expect(size.isChecked == true)
    #expect(size.sensors.map(\.id) == ["pressure"])
    #expect(size.curve(for: size.sensors[0]).points.map { [$0.x, $0.y] } == [
        [0, 0.0698697], [0.196891, 0.144105], [0.689119, 0.812227], [1, 1],
    ])

    // Opacity has no on/off switch in the pixel engine.
    let opacity = try #require(p.curveOption("Opacity"))
    #expect(opacity.isChecked == nil)
    #expect(opacity.useCurve)

    #expect(p.curveOption("Flow")?.useCurve == false)
    #expect(p.texture?.isEnabled == false)
}

@Test func loadsImageTipsFromBundle() throws {
    let bundle = try KritaBundle(url: kritaDefaults)
    let imageTipped = try bundle.presetPaths.map { try bundle.preset(at: $0) }.filter {
        if case .image = $0.brushTip?.shape { true } else { false }
    }
    #expect(!imageTipped.isEmpty)
    for p in imageTipped { #expect(p.tipImage(in: bundle)?.isEmpty == false, "\(p.name)") }
}

@Test func softTipsCarryTheirCurve() throws {
    let bundle = try KritaBundle(url: kritaDefaults)
    let soft = try bundle.presetPaths.compactMap { path -> MaskGenerator? in
        guard case .auto(let mask) = try bundle.preset(at: path).brushTip?.shape, mask.falloff == "soft"
        else { return nil }
        return mask
    }
    #expect(!soft.isEmpty)
    #expect(soft.allSatisfy { $0.softnessCurve != nil })
}

@Test func readsSmudgePresets() throws {
    let (round, _) = try preset("Round mixing brush")
    #expect(round.paintop == "colorsmudge")
    #expect(round.bool("PaintOpSettings/isAirbrushing") == true)
    #expect(round.curveOption("ColorRate")?.isChecked == true)
    #expect(round.curveOption("SmudgeRate")?.isChecked == true)

    let (blender, _) = try preset("k) Blender Basic")
    #expect(blender.name == "k)_Blender_Basic")
    #expect(blender.version == "2.2")
    #expect(blender.curveOption("SmudgeRadius")?.strength == 0.41)

    let texture = try #require(blender.texture)
    #expect(texture.isEnabled)
    #expect(texture.maximumOffsetX == 140)
    #expect(texture.pattern?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
    let strength = try #require(blender.curveOption("Texture/Strength/"))
    #expect(strength.sensors.first?.curve?.points.count == 3)
}

// MARK: Parsing pieces

@Test func parsesCurveStrings() {
    #expect(KritaCurve(string: "1,1;0,0.5;")?.points == [.init(x: 0, y: 0.5), .init(x: 1, y: 1)])
    #expect(KritaCurve(string: "0,0;") == nil)
    #expect(KritaCurve(string: "") == nil)
}

@Test func unwrapsCDATAWithMarkupInside() {
    #expect(unwrapCDATA("<a><![CDATA[<b x=\"1\"/> & ]]></a>") == "<a>&lt;b x=\"1\"/&gt; &amp; </a>")
}

@Test func rejectsNonPNGPreset() {
    #expect(throws: KritaPreset.ParseError.notAPNG) { try KritaPreset(data: Data("<Preset/>".utf8)) }
}
