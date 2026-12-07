import Accelerate
import CoreGraphics

/// one stroke's coverage of the canvas, built up dab by dab
public struct StrokeBuffer: Sendable {
    public let width: Int
    public let height: Int
    /// 0…1 per canvas pixel, row by row
    public private(set) var coverage: [Float]
    /// pixels stamped since the last clear
    public private(set) var dirty = CGRect.null
    /// opacity the stroke's recent dabs settle toward
    private var averageOpacity: Float = 0

    /// share of the gap the average closes toward a weaker dab's opacity
    static let averageDrift: Float = 0.1

    public init(width: Int, height: Int) {
        self.width = max(width, 0)
        self.height = max(height, 0)
        coverage = [Float](repeating: 0, count: self.width * self.height)
    }

    /// pulls the pixels under a dab up toward `opacity`, by `flow` of the way
    public mutating func stamp(_ mask: DabMask, opacity: CGFloat, flow: CGFloat) {
        let opacity = Float(min(max(opacity, 0), 1)), flow = Float(min(max(flow, 0), 1))
        averageOpacity = averageOpacity < opacity
            ? opacity
            : averageOpacity + (opacity - averageOpacity) * Self.averageDrift
        let average = averageOpacity

        let left = max(mask.x, 0), right = min(mask.x + mask.width, width)
        let top = max(mask.y, 0), bottom = min(mask.y + mask.height, height)
        guard left < right, top < bottom else { return }

        for y in top..<bottom {
            for x in left..<right {
                let cover = mask.coverage[(y - mask.y) * mask.width + (x - mask.x)]
                let index = y * width + x
                let current = coverage[index]
                let full: Float
                if average > opacity {
                    // a dab weaker than the ones before it settles toward their average
                    full = average > current ? current + cover * opacity * (1 - current / average) : current
                } else {
                    full = opacity > current ? current + (opacity - current) * cover : current
                }
                coverage[index] = current + (full - current) * flow
            }
        }
        dirty = dirty.union(CGRect(x: left, y: top, width: right - left, height: bottom - top))
    }

    /// the stroke inside `rect` as premultiplied RGBA, row by row
    public func pixels(in rect: CGRect, color: SIMD3<Float>, opacity: Float) -> [Float] {
        let rect = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !rect.isEmpty else { return [] }
        let left = Int(rect.minX), top = Int(rect.minY), columns = Int(rect.width), rows = Int(rect.height)
        let scales = [color.x * opacity, color.y * opacity, color.z * opacity, opacity]
        var pixels = [Float](repeating: 0, count: columns * rows * scales.count)
        coverage.withUnsafeBufferPointer { coverage in
            pixels.withUnsafeMutableBufferPointer { pixels in
                guard let covered = coverage.baseAddress, let painted = pixels.baseAddress else { return }
                for row in 0..<rows {
                    for (channel, scale) in scales.enumerated() {
                        var scale = scale
                        vDSP_vsmul(covered + (top + row) * width + left, 1, &scale,
                                   painted + row * columns * scales.count + channel, scales.count,
                                   vDSP_Length(columns))
                    }
                }
            }
        }
        return pixels
    }

    /// empties the buffer for the next stroke
    public mutating func clear() {
        if !dirty.isNull {
            for y in Int(dirty.minY)..<Int(dirty.maxY) {
                for x in Int(dirty.minX)..<Int(dirty.maxX) {
                    coverage[y * width + x] = 0
                }
            }
        }
        dirty = .null
        averageOpacity = 0
    }
}
