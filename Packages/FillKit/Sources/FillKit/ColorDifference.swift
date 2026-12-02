import Foundation

/// Krita's `differenceA` for 8-bit sRGB: CIE Lab (D50) distance with alpha weighted like lightness, 0…255
/// a fully transparent pixel compares by alpha alone, so every transparent pixel matches every other
/// threshold 1 is Krita's exact-match special case
struct ColorDifference {
    private let reference: UInt32
    private let referenceLab: Lab
    private let exact: Bool
    private var cache: [UInt32: UInt8] = [:]

    init(reference: UInt32, threshold: Int) {
        self.reference = reference
        referenceLab = Lab(reference)
        exact = threshold == 1
    }

    mutating func callAsFunction(_ pixel: UInt32) -> UInt8 {
        if pixel == reference { return 0 }
        let alpha = pixel >> 24, referenceAlpha = reference >> 24
        if exact { return alpha == 0 && referenceAlpha == 0 ? 0 : 255 }
        if alpha == 0 || referenceAlpha == 0 {
            let delta = abs(Int(alpha) - Int(referenceAlpha))
            return UInt8((Double(delta) * 100 / 255).rounded())
        }
        if let cached = cache[pixel] { return cached }
        let lab = Lab(pixel)
        let dL = lab.l - referenceLab.l, da = lab.a - referenceLab.a, db = lab.b - referenceLab.b
        let dAlpha = (lab.alpha - referenceLab.alpha) * 100
        let result = UInt8(min((dL * dL + da * da + db * db + dAlpha * dAlpha).squareRoot(), 255))
        cache[pixel] = result
        return result
    }
}

private struct Lab {
    let l: Double
    let a: Double
    let b: Double
    /// 0…1
    let alpha: Double

    init(_ pixel: UInt32) {
        let alpha8 = Double(pixel >> 24)
        alpha = alpha8 / 255
        // straight colour from premultiplied bytes
        func channel(_ shift: UInt32) -> Double {
            guard alpha8 > 0 else { return 0 }
            return Self.linear[min(Int((Double((pixel >> shift) & 0xFF) * 255 / alpha8).rounded()), 255)]
        }
        let r = channel(0), g = channel(8), b = channel(16)
        // sRGB to XYZ, Bradford-adapted to D50 like an ICC profile connection space
        let x = (0.4360747 * r + 0.3850649 * g + 0.1430804 * b) / 0.9642
        let y = 0.2225045 * r + 0.7168786 * g + 0.0606169 * b
        let z = (0.0139322 * r + 0.0971045 * g + 0.7141733 * b) / 0.8249
        let fx = Self.f(x), fy = Self.f(y), fz = Self.f(z)
        l = 116 * fy - 16
        a = 500 * (fx - fy)
        self.b = 200 * (fy - fz)
    }

    private static func f(_ t: Double) -> Double {
        let delta = 6.0 / 29
        return t > delta * delta * delta ? cbrt(t) : t / (3 * delta * delta) + 4.0 / 29
    }

    /// sRGB byte to linear light
    private static let linear: [Double] = (0..<256).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
}
