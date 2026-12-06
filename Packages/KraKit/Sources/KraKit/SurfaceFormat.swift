import CoreGraphics

/// how a surface stores pixels
/// premultiplied RGBA at the depth of the layer it paints
public struct SurfaceFormat: Sendable {
    public let bitsPerComponent: Int
    public let isFloat: Bool
    public let space: CGColorSpace
    /// the layer stores gray pixels
    public let isGray: Bool

    public static let standard = SurfaceFormat(bitsPerComponent: 8, isFloat: false,
                                               space: CGColorSpace(name: CGColorSpace.sRGB)!)

    public var bytesPerPixel: Int { 4 * bitsPerComponent / 8 }

    public var bitmapInfo: UInt32 {
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        if isFloat { info.insert(.floatComponents) }
        switch bitsPerComponent {
        case 16: info.insert(.byteOrder16Little)
        case 32: info.insert(.byteOrder32Little)
        default: break
        }
        return info.rawValue
    }

    /// gray layers paint in an RGB space with the same curve
    public init(bitsPerComponent: Int, isFloat: Bool, space: CGColorSpace) {
        self.bitsPerComponent = bitsPerComponent
        self.isFloat = isFloat
        self.isGray = space.model == .monochrome
        self.space = space.model == .rgb ? space
            : CGColorSpace(name: isFloat ? CGColorSpace.extendedLinearSRGB
                           : bitsPerComponent > 8 ? CGColorSpace.linearSRGB : CGColorSpace.sRGB)!
    }

    public init(of image: CGImage) {
        self.init(bitsPerComponent: image.bitsPerComponent, isFloat: image.bitmapInfo.contains(.floatComponents),
                  space: image.colorSpace ?? Self.standard.space)
    }

    public func context(width: Int, height: Int, data: UnsafeMutableRawPointer? = nil,
                        bytesPerRow: Int = 0) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: bitsPerComponent,
                  bytesPerRow: bytesPerRow, space: space, bitmapInfo: bitmapInfo)
    }

    /// a bitmap holding `image`, the way a layer loads for editing
    public func load(_ image: CGImage, bytesPerRow: Int = 0) -> CGContext? {
        guard let context = context(width: image.width, height: image.height, bytesPerRow: bytesPerRow)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }
}
