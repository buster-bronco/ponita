import Accelerate
import CoreGraphics

/// a grain pattern tiled over the canvas that thins every dab it lies under, as a .kpp texture
public struct Texture: Sendable {
    public enum Mode: Sendable {
        case multiply
        case subtract
    }

    /// grain outside `range` is cleared to 0 or filled to 1
    public enum Cutoff: Sendable {
        case clear(ClosedRange<Float>)
        case fill(ClosedRange<Float>)
    }

    /// grain pixels after scaling
    public let width: Int
    public let height: Int
    /// 0…1 per grain pixel, row by row
    let grain: [Float]
    public var mode: Mode
    /// strength fades the grain alone instead of the whole dab
    public var soft: Bool
    /// grain pixels the pattern is shifted by; nil draws one per stroke
    public var offset: (x: Int?, y: Int?)

    /// `tone` is 0…1 per pattern pixel, row by row, with see-through pixels counted as white;
    /// a count that differs from `width * height` gives a texture that changes nothing
    public init(width: Int, height: Int, tone: [Float], scale: CGFloat = 1,
                brightness: Float = 0, contrast: Float = 1, invert: Bool = false, neutralPoint: Float = 0.5,
                cutoff: Cutoff? = nil, mode: Mode = .multiply, soft: Bool = false, offset: (x: Int?, y: Int?) = (0, 0)) {
        self.mode = mode
        self.soft = soft
        self.offset = offset
        guard width > 0, height > 0, tone.count == width * height else {
            self.width = 0
            self.height = 0
            grain = []
            return
        }
        var columns = width, rows = height
        var values = tone
        if scale > 0, scale != 1 {
            columns = max(Int((CGFloat(width) * scale).rounded()), 2)
            rows = max(Int((CGFloat(height) * scale).rounded()), 2)
            var scaled = [Float](repeating: 0, count: columns * rows)
            values.withUnsafeMutableBytes { from in
                scaled.withUnsafeMutableBytes { to in
                    var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(height),
                                               width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.stride)
                    var destination = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(rows),
                                                    width: vImagePixelCount(columns),
                                                    rowBytes: columns * MemoryLayout<Float>.stride)
                    _ = vImageScale_PlanarF(&source, &destination, nil, vImage_Flags(kvImageHighQualityResampling))
                }
            }
            values = scaled
        }
        self.width = columns
        self.height = rows
        grain = values.map { value in
            var value = min(max((value - brightness - 0.5) * contrast + 0.5, 0), 1)
            if invert { value = 1 - value }
            // bends the curve so the neutral point lands on mid-gray
            value = neutralPoint == 1 || (neutralPoint != 0 && value <= neutralPoint)
                ? value / (2 * neutralPoint)
                : 0.5 + (value - neutralPoint) / (2 - 2 * neutralPoint)
            switch cutoff {
            case .clear(let range) where !range.contains(value): return 0
            case .fill(let range) where !range.contains(value): return 1
            default: return value
            }
        }
    }

    /// the shift for one stroke, drawing the random axes
    public func strokeOffset() -> (x: Int, y: Int) {
        (offset.x ?? (width > 0 ? .random(in: 0..<width) : 0),
         offset.y ?? (height > 0 ? .random(in: 0..<height) : 0))
    }

    /// thins `mask` by the grain under it; `strength` is 0…1
    public func apply(to mask: inout DabMask, strength: CGFloat, offset: (x: Int, y: Int)) {
        guard width > 0, height > 0, mask.width > 0, mask.height > 0 else { return }
        let strength = Float(min(max(strength, 0), 1)), weaker = 1 - strength
        let thin: (Float, Float) -> Float = switch (mode, soft) {
        case (.multiply, false): { cover, grain in cover * grain * strength }
        case (.multiply, true): { cover, grain in cover * (1 - strength * (1 - grain)) }
        case (.subtract, false): { cover, grain in max(cover - (grain + weaker), 0) }
        case (.subtract, true): { cover, grain in max(cover - grain * strength, 0) }
        }
        for row in 0..<mask.height {
            let grainRow = Self.wrap(mask.y + row - offset.y, height) * width
            let startColumn = Self.wrap(mask.x - offset.x, width)
            for column in 0..<mask.width {
                let index = row * mask.width + column
                let cover = mask.coverage[index]
                guard cover > 0 else { continue }
                mask.coverage[index] = thin(cover, grain[grainRow + (startColumn + column) % width])
            }
        }
    }

    private static func wrap(_ value: Int, _ size: Int) -> Int {
        let remainder = value % size
        return remainder < 0 ? remainder + size : remainder
    }
}
