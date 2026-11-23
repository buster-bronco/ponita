import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import KraKit

private let calas = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "examples/kra/calas.kra")

@Test func lzfRoundTripsLiteralsAndBackReferences() {
    // "abcabcabcX": literal "abc", back-ref length 6 at distance 3, literal "X"
    let input: [UInt8] = [2, 97, 98, 99, (4 << 5) | 0, 2, 0, 88]
    var output = [UInt8](repeating: 0, count: 10)
    let written = input.withUnsafeBufferPointer { i in
        output.withUnsafeMutableBufferPointer { lzfDecompress(i, into: $0) }
    }
    #expect(written == 10)
    #expect(String(decoding: output, as: UTF8.self) == "abcabcabcX")
}

/// Stacks the decoded layers and checks the result against Krita's own flattened image.
@Test func decodedLayersMatchMergedImage() throws {
    let kra = try KraArchive(url: calas)
    let doc = try kra.document()
    let ours = try #require(context(width: doc.width, height: doc.height))
    try composite(doc.layers, into: ours, kra: kra, doc: doc)

    let mergedData = try kra.data(at: "mergedimage.png")
    let source = try #require(CGImageSourceCreateWithData(mergedData as CFData, nil))
    let merged = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let theirs = try #require(context(width: doc.width, height: doc.height))
    theirs.draw(merged, in: CGRect(x: 0, y: 0, width: doc.width, height: doc.height))

    if let dir = ProcessInfo.processInfo.environment["DUMP_DIR"] {
        for (name, c) in [("ours", ours), ("theirs", theirs)] {
            let dest = CGImageDestinationCreateWithURL(URL(filePath: dir + "/" + name + ".png") as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, c.makeImage()!, nil); CGImageDestinationFinalize(dest)
        }
    }
    let a = ours.data!.assumingMemoryBound(to: UInt8.self)
    let b = theirs.data!.assumingMemoryBound(to: UInt8.self)
    let count = ours.bytesPerRow * doc.height
    var off = 0
    for i in 0..<count where abs(Int(a[i]) - Int(b[i])) > 3 { off += 1 }
    // allow a little rounding noise
    #expect(Double(off) / Double(count) < 0.001, "\(off) of \(count) channel values differ")
}

private func context(width: Int, height: Int) -> CGContext? {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
}

/// Normal blending only, which is all the example uses.
private func composite(_ layers: [Layer], into ctx: CGContext, kra: KraArchive, doc: KraDocument) throws {
    let rect = CGRect(x: 0, y: 0, width: doc.width, height: doc.height)
    for layer in layers.reversed() where layer.visible {
        #expect(layer.compositeOp == "normal")
        ctx.saveGState()
        ctx.setAlpha(layer.opacityFraction)
        if layer.inheritsAlpha { ctx.setBlendMode(.sourceAtop) }
        switch layer.kind {
        case .paint:
            ctx.draw(try kra.image(of: layer, in: doc), in: rect)
        case .group:
            let group = try #require(context(width: doc.width, height: doc.height))
            try composite(layer.children ?? [], into: group, kra: kra, doc: doc)
            ctx.draw(group.makeImage()!, in: rect)
        case .generator:
            ctx.setFillColor(try #require(kra.fillColor(of: layer, in: doc)))
            ctx.fill(rect)
        default:
            Issue.record("unexpected \(layer.kind)")
        }
        ctx.restoreGState()
    }
}
