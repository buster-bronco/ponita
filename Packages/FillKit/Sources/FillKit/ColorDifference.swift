import Accelerate
import CoreGraphics
import simd

/// Krita's `differenceA`: euclidean distance in Lab space, scaled to 0…255, with alpha difference added in
/// a fully transparent pixel compares by alpha alone, so every transparent pixel matches every other
func colorDifferences(in image: RGBAImage, to reference: UInt32, exact: Bool) -> [UInt8]? {
    let referenceBytes = withUnsafeBytes(of: reference.littleEndian) { Array($0) }
    guard let lab = labA16(image.pixels, width: image.width, height: image.height),
          let referenceLab = labA16(referenceBytes, width: 1, height: 1) else { return nil }
    // 16-bit Lab spreads L's 0…100 and the 255 units of a and b over the full range; alpha is scaled like L
    let scale = SIMD4<Float>(100, 255, 255, 100) / 65535
    let origin = SIMD4<Float>(SIMD4(referenceLab))
    let referenceAlpha = Int(reference >> 24)
    var out = [UInt8](repeating: 0, count: image.width * image.height)
    image.pixels.withUnsafeBytes { raw in
        let pixels = raw.bindMemory(to: UInt32.self)
        // runs of one colour reuse the last answer
        var last = reference, lastValue: UInt8 = 0
        for i in pixels.indices {
            let pixel = pixels[i]
            if pixel != last {
                last = pixel
                let alpha = Int(pixel >> 24)
                // `exact` is special case, only identical pixels match
                if exact {
                    lastValue = alpha == 0 && referenceAlpha == 0 ? 0 : 255
                } else if alpha == 0 || referenceAlpha == 0 {
                    lastValue = UInt8((Double(abs(alpha - referenceAlpha)) * 100 / 255).rounded())
                } else {
                    let color = SIMD4<Float>(SIMD4(lab[i * 4..<i * 4 + 4]))
                    lastValue = UInt8(min(simd_length((color - origin) * scale), 255))
                }
            }
            out[i] = lastValue
        }
    }
    return out
}

/// premultiplied sRGB `pixels` as straight-alpha 16-bit L, a, b, alpha
private func labA16(_ pixels: [UInt8], width: Int, height: Int) -> [UInt16]? {
    guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
          let lab = CGColorSpace(name: CGColorSpace.genericLab),
          let source = vImage_CGImageFormat(
            bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: sRGB,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)),
          let destination = vImage_CGImageFormat(
            bitsPerComponent: 16, bitsPerPixel: 64, colorSpace: lab,
            bitmapInfo: [CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), .byteOrder16Little]),
          let converter = try? vImageConverter.make(sourceFormat: source, destinationFormat: destination)
    else { return nil }
    var out = [UInt16](repeating: 0, count: width * height * 4)
    let converted: Void? = pixels.withUnsafeBytes { from in
        out.withUnsafeMutableBytes { to in
            let fromBuffer = vImage_Buffer(
                data: UnsafeMutableRawPointer(mutating: from.baseAddress), height: vImagePixelCount(height),
                width: vImagePixelCount(width), rowBytes: width * 4)
            var toBuffer = vImage_Buffer(
                data: to.baseAddress, height: vImagePixelCount(height),
                width: vImagePixelCount(width), rowBytes: width * 8)
            return try? converter.convert(source: fromBuffer, destination: &toBuffer)
        }
    }
    return converted == nil ? nil : out
}
