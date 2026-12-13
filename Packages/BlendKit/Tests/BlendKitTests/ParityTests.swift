import BlendKit
import CoreGraphics
import Foundation
import ImageIO
import KraKit
import Testing

private let fixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")

private struct Tile: Decodable {
    let label: String
    let x, y, width, height: Int
}

/// the image as premultiplied 8-bit sRGB, the way blend-parity compares
private func pixels(_ image: CGImage) throws -> [UInt8] {
    var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = try #require(CGContext(
        data: &out, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return out
}

/// each fixture tile holds one mode, or one group setup, over the same base;
/// a mode BlendKit draws must land within 2/255 of Krita's own render of the file
@Test(arguments: ["blend-modes", "blend-groups"])
func modesBlendKitDrawsMatchKrita(fixture: String) throws {
    let ours = try #require(try KraArchive(url: fixtures.appending(path: "\(fixture).kra")).render())
    let source = try #require(CGImageSourceCreateWithURL(fixtures.appending(path: "\(fixture).png") as CFURL, nil))
    let reference = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let tiles = try JSONDecoder().decode([Tile].self, from: Data(contentsOf: fixtures.appending(path: "\(fixture).tiles.json")))
    let a = try pixels(ours), b = try pixels(reference), width = reference.width

    for tile in tiles {
        let mode = String(tile.label[..<(tile.label.lastIndex(of: " ") ?? tile.label.endIndex)])
        guard fixture == "blend-groups" || BlendMode(krita: mode) != nil else { continue }
        var worst = 0
        for y in tile.y ..< tile.y + tile.height {
            for i in (y * width + tile.x) * 4 ..< (y * width + tile.x + tile.width) * 4 {
                worst = max(worst, abs(Int(a[i]) - Int(b[i])))
            }
        }
        #expect(worst <= 2, "\(tile.label) is \(worst)/255 off Krita")
    }
}
