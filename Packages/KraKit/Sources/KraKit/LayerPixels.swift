import Accelerate
import CoreGraphics
import Foundation

extension KraArchive {
    public enum PixelError: Error, Equatable {
        case malformed(String)
        /// Only 8-bit RGBA layers are read.
        case unsupportedPixelSize(Int)
    }

    /// A paint layer's pixels as an image the size of the document,
    /// with the layer's offset applied and anything outside the canvas cropped.
    public func image(of layer: Layer, in document: KraDocument) throws -> CGImage {
        let base = "\(document.name)/layers/\(layer.filename)"
        let tiles = try TiledData(try data(at: base))

        let width = document.width, height = document.height
        // Krita's 8-bit RGBA is BGRA in memory, not premultiplied.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        if let fill = try? data(at: base + ".defaultpixel"), fill.count == 4, fill.contains(where: { $0 != 0 }) {
            for i in stride(from: 0, to: pixels.count, by: 4) {
                for c in 0..<4 { pixels[i + c] = fill[fill.startIndex + c] }
            }
        }

        try pixels.withUnsafeMutableBufferPointer { out in
            try tiles.forEachTile { originX, originY, tile in
                let left = originX + layer.x, top = originY + layer.y
                let cols = max(0, min(tiles.tileWidth, width - left) - max(0, -left))
                guard cols > 0 else { return }
                let firstCol = max(0, -left)
                for row in 0..<tiles.tileHeight {
                    let y = top + row
                    guard y >= 0, y < height else { continue }
                    let src = (row * tiles.tileWidth + firstCol) * 4
                    let dst = (y * width + left + firstCol) * 4
                    UnsafeMutableRawPointer(out.baseAddress! + dst)
                        .copyMemory(from: tile.baseAddress! + src, byteCount: cols * 4)
                }
            }
        }

        let space = (try? data(at: base + ".icc")).flatMap { CGColorSpace(iccData: $0 as CFData) }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                width: width, height: height,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                                         | CGImageAlphaInfo.first.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false,
                intent: .defaultIntent)
        else { throw PixelError.malformed("couldn't build image for \(base)") }
        return image
    }

    /// Fill colour of a "color" generator layer (Krita's Fill Layer), if that's what it is.
    public func fillColor(of layer: Layer, in document: KraDocument) -> CGColor? {
        guard layer.kind == .generator,
              let config = try? data(at: "\(document.name)/layers/\(layer.filename).filterconfig"),
              let text = String(data: config, encoding: .utf8),
              let hash = text.range(of: "#")
        else { return nil }
        let hex = text[hash.upperBound...].prefix { $0.isHexDigit }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return CGColor(
            srgbRed: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1)
    }
}

/// a text header, then per tile `x,y,LZF,<size>\n` and `size` bytes whose first byte says
/// whether the rest is LZF-compressed planar data (1) or raw interleaved pixels (0).
struct TiledData {
    let tileWidth: Int
    let tileHeight: Int
    let pixelSize: Int
    private let data: [UInt8]
    private let tileCount: Int
    private let bodyStart: Int

    init(_ data: Data) throws {
        self.data = [UInt8](data)
        var cursor = 0
        var header: [String: Int] = [:]
        while header["DATA"] == nil {
            guard let line = Self.line(in: self.data, from: &cursor) else {
                throw KraArchive.PixelError.malformed("header")
            }
            let parts = line.split(separator: " ")
            guard parts.count == 2, let value = Int(parts[1]) else { continue }
            header[String(parts[0])] = value
        }
        guard header["VERSION"] == 2,
              let tileWidth = header["TILEWIDTH"], let tileHeight = header["TILEHEIGHT"],
              let pixelSize = header["PIXELSIZE"], let count = header["DATA"]
        else { throw KraArchive.PixelError.malformed("header \(header)") }
        guard pixelSize == 4 else { throw KraArchive.PixelError.unsupportedPixelSize(pixelSize) }
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.pixelSize = pixelSize
        self.tileCount = count
        self.bodyStart = cursor
    }

    /// Calls `body` with each tile's top-left (layer coordinates) and its interleaved pixels.
    func forEachTile(_ body: (Int, Int, UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        let tileBytes = tileWidth * tileHeight * pixelSize
        var planar = [UInt8](repeating: 0, count: tileBytes)
        var pixels = [UInt8](repeating: 0, count: tileBytes)
        var cursor = bodyStart

        for _ in 0..<tileCount {
            guard let line = Self.line(in: data, from: &cursor) else {
                throw KraArchive.PixelError.malformed("tile header")
            }
            let fields = line.split(separator: ",")
            guard fields.count == 4, fields[2] == "LZF",
                  let x = Int(fields[0]), let y = Int(fields[1]), let size = Int(fields[3]),
                  size >= 1, cursor + size <= data.count
            else { throw KraArchive.PixelError.malformed("tile header \(line)") }

            let payload = cursor + 1 ..< cursor + size
            cursor += size

            if data[payload.lowerBound - 1] == 1 {
                try data.withUnsafeBufferPointer { input in
                    try planar.withUnsafeMutableBufferPointer { output in
                        let written = lzfDecompress(UnsafeBufferPointer(rebasing: input[payload]), into: output)
                        guard written == tileBytes else {
                            throw KraArchive.PixelError.malformed("tile \(x),\(y) decompressed to \(written) bytes")
                        }
                    }
                }
                // Compressed tiles store each channel as its own plane.
                interleave(planar, into: &pixels)
            } else {
                guard payload.count == tileBytes else {
                    throw KraArchive.PixelError.malformed("raw tile \(x),\(y) is \(payload.count) bytes")
                }
                pixels.replaceSubrange(0..<tileBytes, with: data[payload])
            }

            try pixels.withUnsafeBufferPointer { try body(x, y, $0) }
        }
    }

    /// Four 8-bit planes → interleaved pixels, keeping channel order.
    private func interleave(_ planar: [UInt8], into pixels: inout [UInt8]) {
        let count = tileWidth * tileHeight
        planar.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                func plane(_ c: Int) -> vImage_Buffer {
                    vImage_Buffer(data: UnsafeMutableRawPointer(mutating: src.baseAddress! + c * count),
                                  height: vImagePixelCount(tileHeight), width: vImagePixelCount(tileWidth),
                                  rowBytes: tileWidth)
                }
                var p0 = plane(0), p1 = plane(1), p2 = plane(2), p3 = plane(3)
                var out = vImage_Buffer(data: dst.baseAddress!,
                                        height: vImagePixelCount(tileHeight), width: vImagePixelCount(tileWidth),
                                        rowBytes: tileWidth * 4)
                vImageConvert_Planar8toARGB8888(&p0, &p1, &p2, &p3, &out, vImage_Flags(kvImageNoFlags))
            }
        }
    }

    private static func line(in data: [UInt8], from cursor: inout Int) -> String? {
        guard let end = data[cursor...].firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        defer { cursor = end + 1 }
        return String(decoding: data[cursor..<end], as: UTF8.self)
    }
}

/// liblzf decompression. Returns bytes written, or -1 if the input is corrupt
/// or doesn't fit the output.
func lzfDecompress(_ input: UnsafeBufferPointer<UInt8>, into output: UnsafeMutableBufferPointer<UInt8>) -> Int {
    var ip = 0, op = 0
    while ip < input.count {
        var ctrl = Int(input[ip]); ip += 1
        if ctrl < 32 {
            // literal run of ctrl + 1 bytes
            ctrl += 1
            guard ip + ctrl <= input.count, op + ctrl <= output.count else { return -1 }
            UnsafeMutableRawPointer(output.baseAddress! + op)
                .copyMemory(from: input.baseAddress! + ip, byteCount: ctrl)
            ip += ctrl; op += ctrl
        } else {
            // back reference
            var length = ctrl >> 5
            var ref = op - ((ctrl & 0x1f) << 8) - 1
            if length == 7 {
                guard ip < input.count else { return -1 }
                length += Int(input[ip]); ip += 1
            }
            guard ip < input.count else { return -1 }
            ref -= Int(input[ip]); ip += 1
            length += 2
            guard ref >= 0, op + length <= output.count else { return -1 }
            // The source may overlap what we're writing (a repeating pattern),
            // so copy at most one period at a time.
            let base = output.baseAddress!
            let distance = op - ref
            if distance == 1 {
                (base + op).update(repeating: base[ref], count: length)
            } else {
                var done = 0
                while done < length {
                    let chunk = min(distance, length - done)
                    (base + op + done).update(from: base + ref + done, count: chunk)
                    done += chunk
                }
            }
            op += length
        }
    }
    return op
}
