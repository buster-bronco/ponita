import Accelerate

/// how Krita's Fill tool picks the pixels a click fills
public struct RegionFill: Codable, Sendable, Equatable {
    /// 1…100, how far a colour can differ from the clicked one and still join the region
    public var threshold = 8
    /// 0…100 percent of the threshold that fills fully opaque; past it, coverage fades out toward the threshold
    public var spread = 100
    /// 0…32, widest gap in an outline a contiguous fill stays behind
    public var gap = 0
    /// a contiguous fill covers everything up to this colour; nil fills pixels like the clicked one
    public var boundaryColor: UInt32?
    /// -40…40, pixels the filled area grows by; negative shrinks it
    public var grow = 0
    /// 0…40, pixels the edge of the filled area blurs over
    public var feather = 0
    /// softens the edge by one pixel; feather replaces it
    public var antialias = true

    public init() {}

    /// coverage of the region clicked at (`x`, `y`) in `image`
    /// contiguous keeps only what connects to the click; `boundary`'s empty pixels are walls
    public func mask(in image: RGBAImage, x: Int, y: Int, contiguous: Bool, boundary: Mask? = nil) -> Mask {
        guard (0..<image.width).contains(x), (0..<image.height).contains(y) else {
            return Mask(width: image.width, height: image.height)
        }
        var coverage = if contiguous, let boundaryColor {
            coverage(of: image, like: boundaryColor).inverted
        } else {
            coverage(of: image, like: image.pixel(x: x, y: y))
        }
        if let boundary { coverage = coverage.intersection(boundary) }
        guard contiguous else { return coverage }
        let connected = coverage.intersection(flood(coverage, fromX: x, y: y))
        guard gap > 0 else { return connected }
        let radius = (gap + 1) / 2
        // shrink the area so gaps close
        let open = coverage.mapped((0...255).map { $0 == 0 ? 0 : 255 }).eroded(by: radius)
        var tap = Mask(width: image.width, height: image.height)
        tap[x, y] = 255
        let reached = flood(open, from: connected.intersection(tap.dilated(by: radius + 1)))
        // too thin to shrink
        guard reached.values.contains(255) else { return connected }
        // grow back, staying off the areas behind a closed gap
        let behind = open.subtracting(reached).dilated(by: radius)
        return connected.intersection(reached.dilated(by: radius + 1).subtracting(behind))
    }

    /// `mask` after the grow, feather and anti-aliasing options
    public func adjusted(_ mask: Mask) -> Mask {
        var grown = grow < 0 ? mask.eroded(by: -grow) : mask.dilated(by: grow)
        if feather > 0 {
            var blurred = grown
            let side = UInt32(feather * 2 + 1)
            grown.withBuffer { from in
                blurred.withBuffer { to in
                    _ = vImageTentConvolve_Planar8(&from, &to, nil, 0, 0, side, side, 0,
                                                   vImage_Flags(kvImageEdgeExtend))
                }
            }
            return blurred
        }
        guard antialias else { return grown }
        // half coverage on the pixels around the edge
        var half = [UInt8](repeating: 0, count: 256)
        half[255] = 128
        return grown.union(grown.dilated(by: 1).mapped(half))
    }

    /// each pixel's opacity from its difference to `reference`, by Krita's hard and soft selection policies
    func coverage(of image: RGBAImage, like reference: UInt32) -> Mask {
        var out = Mask(width: image.width, height: image.height)
        guard let differences = colorDifferences(in: image, to: reference, exact: threshold == 1) else { return out }
        let softness = 100 - spread
        let opacity: [UInt8] = (0...255).map { d in
            guard softness > 0 else { return d <= threshold ? 255 : 0 }
            guard threshold > 0, d < threshold else { return 0 }
            return UInt8(min((threshold - d) * 255 * 100 / (threshold * softness), 255))
        }
        out.values = differences
        return out.mapped(opacity)
    }
}

/// every pixel 4-connected to (`x`, `y`) through covered pixels of `free`, as a full mask
public func flood(_ free: Mask, fromX x: Int, y: Int) -> Mask {
    let width = free.width, height = free.height
    guard (0..<width).contains(x), (0..<height).contains(y), free[x, y] != 0 else {
        return Mask(width: width, height: height)
    }
    // open pixels all become 1, the seed's connected run of them 255, and the rest 0
    var open = [UInt8](repeating: 1, count: 256)
    open[0] = 0
    var reached = [UInt8](repeating: 0, count: 256)
    reached[255] = 255
    var out = free.mapped(open)
    out.withBuffer {
        _ = vImageFloodFill_Planar8(&$0, nil, vImagePixelCount(x), vImagePixelCount(y), 255, 4, vImage_Flags(kvImageNoFlags))
    }
    return out.mapped(reached)
}

/// flood `free` from every pixel of `seeds`
func flood(_ free: Mask, from seeds: Mask) -> Mask {
    // open is 1, flooded is 255
    var open = [UInt8](repeating: 1, count: 256)
    open[0] = 0
    var reached = [UInt8](repeating: 0, count: 256)
    reached[255] = 255
    var out = free.mapped(open)
    let width = free.width
    out.withBuffer { buffer in
        let values = buffer.data.assumingMemoryBound(to: UInt8.self)
        // skip seeds already flooded
        for i in seeds.values.indices where seeds.values[i] != 0 && values[i] == 1 {
            _ = vImageFloodFill_Planar8(&buffer, nil, vImagePixelCount(i % width), vImagePixelCount(i / width), 255, 4,
                                        vImage_Flags(kvImageNoFlags))
        }
    }
    return out.mapped(reached)
}
