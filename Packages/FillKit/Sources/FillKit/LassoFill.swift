import Accelerate

/// lasso fill: fills closed areas of line art inside a lasso
public struct LassoFill: Codable, Sendable, Equatable {
    /// pixels the lines are grown by to close gaps
    public var gap = 3
    /// pixels the fill goes under the lines; nil is gap + 1
    public var expand: Int?
    /// 0…99 percent; darker pixels count as lines
    public var lineThreshold = 20
    /// also fills thin areas
    public var fillsNarrowAreas = true
    public var antialias = true

    public init() {}

    /// pixels the fill goes under the lines
    public var reach: Int { expand ?? max(gap, 1) + 1 }

    /// line pixels of `image` on a white background
    public func lineArt(in image: RGBAImage) -> Mask {
        var gray = Mask(width: image.width, height: image.height)
        // gray value over white
        let weights: [Int16] = [11, 16, 5, -32]
        image.pixels.withUnsafeBytes { pixels in
            var source = vImage_Buffer(
                data: UnsafeMutableRawPointer(mutating: pixels.baseAddress), height: vImagePixelCount(image.height),
                width: vImagePixelCount(image.width), rowBytes: image.width * 4)
            gray.withBuffer {
                _ = vImageMatrixMultiply_ARGB8888ToPlanar8(&source, &$0, weights, 32, nil, 255 * 32,
                                                           vImage_Flags(kvImageNoFlags))
            }
        }
        let cutoff = Int((255 * (1 - Double(lineThreshold) / 100)).rounded())
        return gray.mapped((0...255).map { $0 < cutoff ? 255 : 0 })
    }

    /// the mask to paint: areas inside `lasso` closed off by `line`
    public func mask(line: Mask, lasso: Mask) -> Mask {
        var out = Mask(width: lasso.width, height: lasso.height)
        guard let bounds = lasso.bounds else { return out }
        // crop to the lasso plus a margin
        let margin = gap + reach + 2
        let left = max(bounds.x - margin, 0), top = max(bounds.y - margin, 0)
        let crop = PixelRect(
            x: left, y: top,
            width: min(bounds.x + bounds.width + margin, lasso.width) - left,
            height: min(bounds.y + bounds.height + margin, lasso.height) - top)
        let lasso = lasso.cropped(to: crop).mapped((0...255).map { $0 < 128 ? 0 : 255 })
        let line = line.cropped(to: crop)

        // grow the lines to close gaps, then flood from outside the lasso
        let free = lasso.subtracting(line.dilated(by: gap))
        let outside = flood(lasso.inverted.union(free), from: lasso.inverted)
        // area near the outside
        let nearOutside = outside.dilated(by: gap)
        let enclosed = free.subtracting(outside)
        let claim = lasso.subtracting(line).subtracting(nearOutside)
        var region: Mask
        if fillsNarrowAreas {
            // thin areas that don't touch the outside
            let touching = flood(claim, from: nearOutside.dilated(by: 1))
            region = flood(claim, from: enclosed).union(claim.subtracting(touching))
        } else {
            region = enclosed.dilated(by: gap + 1).intersection(claim)
        }

        // grow under the line one pixel at a time, up to its middle
        var other = region.union(line).inverted
        for _ in 0..<reach {
            let gained = region.dilated(by: 1).intersection(line).intersection(lasso).subtracting(other)
            guard gained.values.contains(255) else { break }
            let lost = other.dilated(by: 1).intersection(line).subtracting(region)
            region = region.union(gained)
            other = other.union(lost.subtracting(gained))
        }

        if antialias {
            var half = [UInt8](repeating: 0, count: 256)
            half[255] = 128
            region = region.union(region.dilated(by: 1).intersection(lasso).mapped(half))
        }
        for y in 0..<crop.height {
            let to = (crop.y + y) * out.width + crop.x
            out.values.replaceSubrange(to..<to + crop.width, with: region.values[y * crop.width..<(y + 1) * crop.width])
        }
        return out
    }
}
