import Accelerate
import CLZF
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
    /// With `keyframe`, that animation frame's pixels and offset instead.
    public func image(of layer: Layer, in document: KraDocument, keyframe: Layer.Keyframe? = nil) throws -> CGImage {
        let base = "\(document.name)/layers/\(keyframe?.frame ?? layer.filename)"
        let offsetX = keyframe?.x ?? layer.x, offsetY = keyframe?.y ?? layer.y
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
                let left = originX + offsetX, top = originY + offsetY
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

        // one profile per layer, shared by its frames
        let space = (try? data(at: "\(document.name)/layers/\(layer.filename).icc")).flatMap { CGColorSpace(iccData: $0 as CFData) }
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
}

/// Krita's tiled layer entry: a text header, then per tile `x,y,LZF,<size>\n` and a flagged payload
enum TileFormat {
    static let version = 2
    static let side = 64
    static let pixelSize = 4

    /// a tile payload's first byte
    enum Flag: UInt8 {
        /// interleaved pixels
        case raw = 0
        /// LZF-compressed planes, one per channel
        case lzf = 1
    }

    static func header(tiles: Int, pixelSize: Int = pixelSize) -> Data {
        Data("VERSION \(version)\nTILEWIDTH \(side)\nTILEHEIGHT \(side)\nPIXELSIZE \(pixelSize)\nDATA \(tiles)\n".utf8)
    }

    /// four 8-bit planes to interleaved pixels, keeping channel order
    static func interleave(_ planar: [UInt8], into pixels: inout [UInt8], width: Int, height: Int) {
        let count = width * height
        planar.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                func plane(_ c: Int) -> vImage_Buffer {
                    vImage_Buffer(data: UnsafeMutableRawPointer(mutating: src.baseAddress! + c * count),
                                  height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                }
                var p0 = plane(0), p1 = plane(1), p2 = plane(2), p3 = plane(3)
                var out = vImage_Buffer(data: dst.baseAddress!, height: vImagePixelCount(height),
                                        width: vImagePixelCount(width), rowBytes: width * 4)
                vImageConvert_Planar8toARGB8888(&p0, &p1, &p2, &p3, &out, vImage_Flags(kvImageNoFlags))
            }
        }
    }
}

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
        guard header["VERSION"] == TileFormat.version,
              let tileWidth = header["TILEWIDTH"], let tileHeight = header["TILEHEIGHT"],
              let pixelSize = header["PIXELSIZE"], let count = header["DATA"]
        else { throw KraArchive.PixelError.malformed("header \(header)") }
        guard pixelSize == TileFormat.pixelSize else { throw KraArchive.PixelError.unsupportedPixelSize(pixelSize) }
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.pixelSize = pixelSize
        self.tileCount = count
        self.bodyStart = cursor
    }

    /// calls `body` with each tile's top-left in layer coordinates and its interleaved pixels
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

            let flag = data[cursor]
            let payload = cursor + 1 ..< cursor + size
            cursor += size

            if flag == TileFormat.Flag.lzf.rawValue {
                let written = payload.isEmpty ? 0 : data.withUnsafeBytes { input in
                    planar.withUnsafeMutableBytes { output in
                        lzf_decompress(input.baseAddress! + payload.lowerBound, UInt32(payload.count),
                                       output.baseAddress, UInt32(output.count))
                    }
                }
                guard written == tileBytes else {
                    throw KraArchive.PixelError.malformed("tile \(x),\(y) decompressed to \(written) bytes")
                }
                TileFormat.interleave(planar, into: &pixels, width: tileWidth, height: tileHeight)
            } else {
                guard payload.count == tileBytes else {
                    throw KraArchive.PixelError.malformed("raw tile \(x),\(y) is \(payload.count) bytes")
                }
                pixels.replaceSubrange(0..<tileBytes, with: data[payload])
            }

            try pixels.withUnsafeBufferPointer { try body(x, y, $0) }
        }
    }

    private static func line(in data: [UInt8], from cursor: inout Int) -> String? {
        guard let end = data[cursor...].firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        defer { cursor = end + 1 }
        return String(decoding: data[cursor..<end], as: UTF8.self)
    }
}

/// tiled layer entry in `space`, unpremultiplied, transparent tiles skipped
func tiledData(of image: CGImage, in space: CGColorSpace) -> Data? {
    let bgra = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.first.rawValue)
    guard var format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space, bitmapInfo: bgra),
          let source = try? vImage.PixelBuffer<vImage.Interleaved8x4>(cgImage: image, cgImageFormat: &format)
    else { return nil }

    let side = TileFormat.side, count = side * side, tileBytes = count * TileFormat.pixelSize
    var planar = [UInt8](repeating: 0, count: tileBytes)
    var tile = [UInt8](repeating: 0, count: tileBytes)
    var packed = [UInt8](repeating: 0, count: tileBytes - 1)
    var body = Data()
    var tiles = 0
    source.withUnsafeVImageBuffer { src in
        for top in stride(from: 0, to: image.height, by: side) {
            for left in stride(from: 0, to: image.width, by: side) {
                let cols = vImagePixelCount(min(side, image.width - left))
                let rows = vImagePixelCount(min(side, image.height - top))
                var region = vImage_Buffer(data: src.data + top * src.rowBytes + left * 4,
                                           height: rows, width: cols, rowBytes: src.rowBytes)
                planar.withUnsafeMutableBytes { out in
                    out.initializeMemory(as: UInt8.self, repeating: 0)
                    func plane(_ c: Int) -> vImage_Buffer {
                        vImage_Buffer(data: out.baseAddress! + c * count, height: rows, width: cols, rowBytes: side)
                    }
                    var p0 = plane(0), p1 = plane(1), p2 = plane(2), p3 = plane(3)
                    vImageConvert_ARGB8888toPlanar8(&region, &p0, &p1, &p2, &p3, vImage_Flags(kvImageNoFlags))
                }
                // BGRA: alpha plane last
                if planar[3 * count ..< 4 * count].allSatisfy({ $0 == 0 }) { continue }

                let written = Int(lzf_compress(planar, UInt32(tileBytes), &packed, UInt32(packed.count)))
                let flag: TileFormat.Flag = written > 0 ? .lzf : .raw
                if flag == .raw { TileFormat.interleave(planar, into: &tile, width: side, height: side) }
                let payload = flag == .lzf ? packed[..<written] : tile[...]
                body.append(contentsOf: Array("\(left),\(top),LZF,\(payload.count + 1)\n".utf8))
                body.append(flag.rawValue)
                body.append(contentsOf: payload)
                tiles += 1
            }
        }
    }
    var data = TileFormat.header(tiles: tiles)
    data.append(body)
    return data
}
