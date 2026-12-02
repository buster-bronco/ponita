/// premultiplied 8-bit RGBA, rows top to bottom
public struct RGBAImage: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 4)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// the pixel's four bytes packed little-endian, red lowest
    public func pixel(x: Int, y: Int) -> UInt32 {
        pixels.withUnsafeBytes { $0.load(fromByteOffset: (y * width + x) * 4, as: UInt32.self) }
    }
}

/// one coverage byte per pixel, rows top to bottom; 0 is empty and 255 full
public struct Mask: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var values: [UInt8]

    public init(width: Int, height: Int, value: UInt8 = 0) {
        self.width = width
        self.height = height
        values = [UInt8](repeating: value, count: width * height)
    }

    public init(width: Int, height: Int, values: [UInt8]) {
        precondition(values.count == width * height)
        self.width = width
        self.height = height
        self.values = values
    }

    public subscript(x: Int, y: Int) -> UInt8 {
        get { values[y * width + x] }
        set { values[y * width + x] = newValue }
    }

    /// the smallest rect holding every covered pixel; nil when nothing is
    public var bounds: PixelRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        values.withUnsafeBufferPointer { v in
            for y in 0..<height {
                let row = y * width
                var first = -1, last = -1
                for x in 0..<width where v[row + x] != 0 {
                    if first < 0 { first = x }
                    last = x
                }
                guard first >= 0 else { continue }
                minX = min(minX, first)
                maxX = max(maxX, last)
                if minY == height { minY = y }
                maxY = y
            }
        }
        guard maxX >= 0 else { return nil }
        return PixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// the pixels inside `rect`, as a mask of the rect's size
    public func cropped(to rect: PixelRect) -> Mask {
        var out = [UInt8](repeating: 0, count: rect.width * rect.height)
        for y in 0..<rect.height {
            let from = (rect.y + y) * width + rect.x
            out.replaceSubrange(y * rect.width..<(y + 1) * rect.width, with: values[from..<from + rect.width])
        }
        return Mask(width: rect.width, height: rect.height, values: out)
    }
}

public struct PixelRect: Sendable, Equatable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
