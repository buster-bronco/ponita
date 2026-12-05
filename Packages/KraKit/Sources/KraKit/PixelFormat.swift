import Accelerate
import CoreGraphics

/// how a Krita colorspace's pixels are stored in a layer entry
public struct PixelFormat: Sendable, Hashable {
    public enum Model: Sendable {
        case rgb
        case gray
    }

    /// colorspace id, like `RGBA16`
    public let id: String
    public let model: Model
    public let bitsPerComponent: Int
    public let isFloat: Bool

    /// nil for models KraKit can't read or write, like CMYK and LAB
    public init?(colorSpace id: String) {
        switch id {
        case "RGBA": (model, bitsPerComponent, isFloat) = (.rgb, 8, false)
        case "RGBA16": (model, bitsPerComponent, isFloat) = (.rgb, 16, false)
        case "RGBAF16": (model, bitsPerComponent, isFloat) = (.rgb, 16, true)
        case "RGBAF32": (model, bitsPerComponent, isFloat) = (.rgb, 32, true)
        case "GRAYA": (model, bitsPerComponent, isFloat) = (.gray, 8, false)
        case "GRAYAU16": (model, bitsPerComponent, isFloat) = (.gray, 16, false)
        case "GRAYAF16": (model, bitsPerComponent, isFloat) = (.gray, 16, true)
        case "GRAYAF32": (model, bitsPerComponent, isFloat) = (.gray, 32, true)
        default: return nil
        }
        self.id = id
    }

    /// every format KraKit reads and writes
    public static let paintable = ["RGBA", "RGBA16", "RGBAF16", "RGBAF32", "GRAYA", "GRAYAU16", "GRAYAF16", "GRAYAF32"]
        .compactMap(PixelFormat.init(colorSpace:))

    /// colour channels plus alpha
    var channels: Int { model == .rgb ? 4 : 2 }
    /// bytes in one pixel
    public var pixelSize: Int { channels * bitsPerComponent / 8 }
    /// integer RGB is stored BGRA, float RGB as RGBA
    var storesBGRA: Bool { model == .rgb && !isFloat }

    /// layout of the images KraKit returns and takes: channels in RGBA or gray-alpha order, alpha last, unpremultiplied
    public var bitmapInfo: CGBitmapInfo {
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
        if isFloat { info.insert(.floatComponents) }
        switch bitsPerComponent {
        case 16: info.insert(.byteOrder16Little)
        case 32: info.insert(.byteOrder32Little)
        default: break
        }
        return info
    }

    func imageFormat(in space: CGColorSpace) -> vImage_CGImageFormat? {
        vImage_CGImageFormat(bitsPerComponent: bitsPerComponent, bitsPerPixel: pixelSize * 8,
                             colorSpace: space, bitmapInfo: bitmapInfo)
    }

    /// swaps the first and third channels of every pixel in `buffer`, between BGRA and RGBA
    func swapRedBlue(_ buffer: inout vImage_Buffer) {
        guard storesBGRA else { return }
        let map: [UInt8] = [2, 1, 0, 3]
        if bitsPerComponent == 8 {
            vImagePermuteChannels_ARGB8888(&buffer, &buffer, map, vImage_Flags(kvImageNoFlags))
        } else {
            vImagePermuteChannels_ARGB16U(&buffer, &buffer, map, vImage_Flags(kvImageNoFlags))
        }
    }

    /// whether `space` can hold this format's colours
    func fits(_ space: CGColorSpace) -> Bool {
        space.model == (model == .rgb ? .rgb : .monochrome)
    }

    /// file name of Krita's default profile for this colorspace
    var defaultProfileName: String {
        (model == .rgb ? "sRGB-elle-V2-" : "Gray-D50-elle-V2-") + (bitsPerComponent > 8 ? "g10" : "srgbtrc") + ".icc"
    }

    /// colour space for a layer without a usable profile, like Krita's defaults
    var defaultSpace: CGColorSpace {
        let linear = bitsPerComponent > 8
        switch model {
        case .rgb: return CGColorSpace(name: linear ? CGColorSpace.extendedLinearSRGB : CGColorSpace.sRGB)!
        case .gray: return CGColorSpace(name: linear ? CGColorSpace.extendedLinearGray : CGColorSpace.extendedGray)!
        }
    }
}

extension KraDocument {
    /// the image's colorspace id when KraKit can't save it, nil when it can
    public var unwritableColorSpace: String? {
        PixelFormat(colorSpace: colorSpace) == nil ? colorSpace : nil
    }
}
