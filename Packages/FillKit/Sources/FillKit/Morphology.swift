import Accelerate

extension Mask {
    /// runs `body` on the values as a planar 8-bit vImage buffer
    mutating func withBuffer<Result>(_ body: (inout vImage_Buffer) -> Result) -> Result {
        let width = width, height = height
        return values.withUnsafeMutableBufferPointer { values in
            var buffer = vImage_Buffer(
                data: values.baseAddress, height: vImagePixelCount(height),
                width: vImagePixelCount(width), rowBytes: width)
            return body(&buffer)
        }
    }

    /// every pixel replaced by `table`'s entry for its value
    func mapped(_ table: [UInt8]) -> Mask {
        var out = self
        out.withBuffer { _ = vImageTableLookUp_Planar8(&$0, &$0, table, vImage_Flags(kvImageNoFlags)) }
        return out
    }

    /// covered pixels spread to everything within `radius` pixels of them
    public func dilated(by radius: Int) -> Mask {
        guard radius > 0 else { return self }
        // a disc: 0 keeps a neighbour's value, 255 ignores it
        let side = radius * 2 + 1
        var kernel = [UInt8](repeating: 255, count: side * side)
        for dy in -radius...radius {
            for dx in -radius...radius where dx * dx + dy * dy <= radius * radius {
                kernel[(dy + radius) * side + dx + radius] = 0
            }
        }
        var source = self, out = Mask(width: width, height: height)
        source.withBuffer { from in
            out.withBuffer { to in
                _ = vImageDilate_Planar8(&from, &to, 0, 0, kernel, vImagePixelCount(side), vImagePixelCount(side),
                                         vImage_Flags(kvImageNoFlags))
            }
        }
        return out
    }

    /// covered pixels within `radius` pixels of an uncovered one cleared
    public func eroded(by radius: Int) -> Mask {
        inverted.dilated(by: radius).inverted
    }

    public var inverted: Mask {
        mapped((0...255).map { 255 - $0 })
    }

    /// the higher coverage of the two at each pixel
    public func union(_ other: Mask) -> Mask {
        combined(with: other, max)
    }

    /// the lower coverage of the two at each pixel
    public func intersection(_ other: Mask) -> Mask {
        combined(with: other, min)
    }

    private func combined(with other: Mask, _ pick: (UInt8, UInt8) -> UInt8) -> Mask {
        var out = self
        out.values.withUnsafeMutableBufferPointer { out in
            other.values.withUnsafeBufferPointer { other in
                for i in out.indices { out[i] = pick(out[i], other[i]) }
            }
        }
        return out
    }

    /// this mask cleared wherever `other` is covered
    public func subtracting(_ other: Mask) -> Mask {
        intersection(other.inverted)
    }
}
