/// how Krita's Fill tool picks the pixels a click fills
public struct RegionFill: Codable, Sendable, Equatable {
    /// 1…100, how far a colour can differ from the clicked one and still join the region
    public var threshold = 8
    /// 0…100 percent of the threshold that fills fully opaque; past it, coverage fades out toward the threshold
    public var spread = 100

    public init() {}

    /// coverage of the region clicked at (`x`, `y`) in `image`
    /// contiguous keeps only what connects to the click; `boundary`'s empty pixels are walls
    public func mask(in image: RGBAImage, x: Int, y: Int, contiguous: Bool, boundary: Mask? = nil) -> Mask {
        guard (0..<image.width).contains(x), (0..<image.height).contains(y) else {
            return Mask(width: image.width, height: image.height)
        }
        var coverage = coverage(of: image, like: image.pixel(x: x, y: y))
        if let boundary {
            for i in coverage.values.indices where boundary.values[i] == 0 { coverage.values[i] = 0 }
        }
        guard contiguous else { return coverage }
        let reach = flood(coverage, fromX: x, y: y)
        for i in coverage.values.indices where reach.values[i] == 0 { coverage.values[i] = 0 }
        return coverage
    }

    /// each pixel's opacity from its difference to `reference`, by Krita's hard and soft selection policies
    func coverage(of image: RGBAImage, like reference: UInt32) -> Mask {
        var difference = ColorDifference(reference: reference, threshold: threshold)
        // opacity by difference, so each distinct difference is worked out once
        let softness = 100 - spread
        let table: [UInt8] = (0...255).map { d in
            guard softness > 0 else { return d <= threshold ? 255 : 0 }
            guard threshold > 0, d < threshold else { return 0 }
            return UInt8(min((threshold - d) * 255 * 100 / (threshold * softness), 255))
        }
        var out = Mask(width: image.width, height: image.height)
        image.pixels.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt32.self)
            out.values.withUnsafeMutableBufferPointer { values in
                var last = reference, lastValue = table[0]
                for i in 0..<pixels.count {
                    let pixel = pixels[i]
                    if pixel != last {
                        last = pixel
                        lastValue = table[Int(difference(pixel))]
                    }
                    values[i] = lastValue
                }
            }
        }
        return out
    }
}

/// every pixel 4-connected to (`x`, `y`) through covered pixels of `free`, as a full mask
public func flood(_ free: Mask, fromX x: Int, y: Int) -> Mask {
    let width = free.width, height = free.height
    var out = Mask(width: width, height: height)
    guard (0..<width).contains(x), (0..<height).contains(y), free[x, y] != 0 else { return out }
    var pending = [(x, y)]
    free.values.withUnsafeBufferPointer { f in
        out.values.withUnsafeMutableBufferPointer { o in
            func open(_ i: Int) -> Bool { f[i] != 0 && o[i] == 0 }
            while let (sx, sy) = pending.popLast() {
                let row = sy * width
                guard open(row + sx) else { continue }
                var left = sx, right = sx
                while left > 0, open(row + left - 1) { left -= 1 }
                while right < width - 1, open(row + right + 1) { right += 1 }
                for i in row + left...row + right { o[i] = 255 }
                // one seed per open run in the rows above and below the span
                for ny in [sy - 1, sy + 1] where (0..<height).contains(ny) {
                    let nrow = ny * width
                    var nx = left
                    while nx <= right {
                        if open(nrow + nx) {
                            pending.append((nx, ny))
                            while nx <= right, open(nrow + nx) { nx += 1 }
                        } else {
                            nx += 1
                        }
                    }
                }
            }
        }
    }
    return out
}
