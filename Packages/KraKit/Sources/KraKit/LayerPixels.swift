import Accelerate
import CLZF
import CoreGraphics
import Foundation

extension KraArchive {
    public enum PixelError: Error, Equatable {
        case malformed(String)
        /// a colour model KraKit doesn't read
        case unsupportedColorSpace(String)
    }

    /// A paint layer's pixels as an image the size of the document,
    /// with the layer's offset applied and anything outside the canvas cropped.
    /// With `keyframe`, that animation frame's pixels and offset instead.
    /// The image keeps the layer's bit depth and profile, in `PixelFormat.bitmapInfo`'s layout.
    public func image(of layer: Layer, in document: KraDocument, keyframe: Layer.Keyframe? = nil) throws -> CGImage {
        let id = layer.colorSpace ?? document.colorSpace
        guard let format = PixelFormat(colorSpace: id) else { throw PixelError.unsupportedColorSpace(id) }
        let base = "\(document.name)/layers/\(keyframe?.frame ?? layer.filename)"
        let offsetX = keyframe?.x ?? layer.x, offsetY = keyframe?.y ?? layer.y
        let pixelSize = format.pixelSize
        let tiles = try TiledData(try data(at: base), pixelSize: pixelSize)

        let width = document.width, height = document.height
        var pixels = [UInt8](repeating: 0, count: width * height * pixelSize)
        if let fill = try? data(at: base + ".defaultpixel"), fill.count == pixelSize, fill.contains(where: { $0 != 0 }) {
            // the default pixel repeated to 16 bytes
            let pattern = [UInt8]((0 ..< 16 / pixelSize).flatMap { _ in fill })
            pixels.withUnsafeMutableBytes { memset_pattern16($0.baseAddress!, pattern, $0.count) }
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
                    let src = (row * tiles.tileWidth + firstCol) * pixelSize
                    let dst = (y * width + left + firstCol) * pixelSize
                    UnsafeMutableRawPointer(out.baseAddress! + dst)
                        .copyMemory(from: tile.baseAddress! + src, byteCount: cols * pixelSize)
                }
            }
            var buffer = vImage_Buffer(data: out.baseAddress, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: width * pixelSize)
            format.swapRedBlue(&buffer)
        }

        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                width: width, height: height,
                bitsPerComponent: format.bitsPerComponent, bitsPerPixel: pixelSize * 8,
                bytesPerRow: width * pixelSize,
                space: colorSpace(of: layer.filename, in: document.name, format: format),
                bitmapInfo: format.bitmapInfo,
                provider: provider, decode: nil, shouldInterpolate: false,
                intent: .defaultIntent)
        else { throw PixelError.malformed("couldn't build image for \(base)") }
        return image
    }

    /// the image's profile, else Krita's default for its colorspace; nil for colour models KraKit doesn't read
    public func colorSpace(of document: KraDocument) -> CGColorSpace? {
        guard let format = PixelFormat(colorSpace: document.colorSpace) else { return nil }
        return (try? data(at: "\(document.name)/annotations/icc"))
            .flatMap { CGColorSpace(iccData: $0 as CFData) }
            .flatMap { format.fits($0) ? $0 : nil } ?? format.defaultSpace
    }

    /// the layer's own profile, shared by its frames, else the image's, else Krita's default for `format`
    func colorSpace(of filename: String, in document: String, format: PixelFormat) -> CGColorSpace {
        ["\(document)/layers/\(filename).icc", "\(document)/annotations/icc"].lazy
            .compactMap { try? self.data(at: $0) }
            .compactMap { CGColorSpace(iccData: $0 as CFData) }
            .first(where: format.fits) ?? format.defaultSpace
    }
}

/// Krita's tiled layer entry: a text header, then per tile `x,y,LZF,<size>\n` and a flagged payload
enum TileFormat {
    static let version = 2
    static let side = 64

    /// a tile payload's first byte
    enum Flag: UInt8 {
        /// interleaved pixels
        case raw = 0
        /// LZF-compressed byte planes: plane i holds byte i of every pixel
        case lzf = 1
    }

    static func header(tiles: Int, pixelSize: Int) -> Data {
        Data("VERSION \(version)\nTILEWIDTH \(side)\nTILEHEIGHT \(side)\nPIXELSIZE \(pixelSize)\nDATA \(tiles)\n".utf8)
    }

    /// one plane per byte of a pixel, each `side` bytes per row, for a tile `width` × `height` pixels
    private static func planes(_ planar: UnsafeMutableRawPointer, pixelSize: Int, width: Int, height: Int) -> [vImage_Buffer] {
        (0..<pixelSize).map { i in
            vImage_Buffer(data: planar + i * side * side, height: vImagePixelCount(height),
                          width: vImagePixelCount(width), rowBytes: side)
        }
    }

    /// byte planes of a tile to interleaved pixels
    static func interleave(_ planar: UnsafeMutableRawPointer, into chunky: UnsafeMutableRawPointer, rowBytes: Int,
                           pixelSize: Int, width: Int, height: Int) {
        let planes = planes(planar, pixelSize: pixelSize, width: width, height: height)
        var channels: [UnsafeMutableRawPointer?] = (0..<pixelSize).map { chunky + $0 }
        planes.withUnsafeBufferPointer { buffers in
            var sources: [UnsafePointer<vImage_Buffer>?] = (0..<pixelSize).map { buffers.baseAddress! + $0 }
            vImageConvert_PlanarToChunky8(&sources, &channels, UInt32(pixelSize), pixelSize,
                                          vImagePixelCount(width), vImagePixelCount(height), rowBytes,
                                          vImage_Flags(kvImageNoFlags))
        }
    }

    /// interleaved pixels to a tile's byte planes
    static func split(_ chunky: UnsafeRawPointer, rowBytes: Int, into planar: UnsafeMutableRawPointer,
                      pixelSize: Int, width: Int, height: Int) {
        let planes = planes(planar, pixelSize: pixelSize, width: width, height: height)
        var channels: [UnsafeRawPointer?] = (0..<pixelSize).map { chunky + $0 }
        planes.withUnsafeBufferPointer { buffers in
            var destinations: [UnsafePointer<vImage_Buffer>?] = (0..<pixelSize).map { buffers.baseAddress! + $0 }
            vImageConvert_ChunkyToPlanar8(&channels, &destinations, UInt32(pixelSize), pixelSize,
                                          vImagePixelCount(width), vImagePixelCount(height), rowBytes,
                                          vImage_Flags(kvImageNoFlags))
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

    init(_ data: Data, pixelSize expected: Int) throws {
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
        guard pixelSize == expected else {
            throw KraArchive.PixelError.malformed("pixel size \(pixelSize), expected \(expected)")
        }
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
                planar.withUnsafeMutableBytes { src in
                    pixels.withUnsafeMutableBytes { dst in
                        TileFormat.interleave(src.baseAddress!, into: dst.baseAddress!, rowBytes: tileWidth * pixelSize,
                                              pixelSize: pixelSize, width: tileWidth, height: tileHeight)
                    }
                }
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

/// tiled layer entry in `format` and `space`, unpremultiplied, transparent tiles skipped
func tiledData(of image: CGImage, in space: CGColorSpace, format: PixelFormat) -> Data? {
    guard let cgFormat = format.imageFormat(in: space),
          var source = try? vImage_Buffer(cgImage: image, format: cgFormat)
    else { return nil }
    defer { source.free() }
    format.swapRedBlue(&source)

    let pixelSize = format.pixelSize
    let side = TileFormat.side, tileBytes = side * side * pixelSize
    var planar = [UInt8](repeating: 0, count: tileBytes)
    var tile = [UInt8](repeating: 0, count: tileBytes)
    var packed = [UInt8](repeating: 0, count: tileBytes - 1)
    var body = Data()
    var tiles = 0
    for top in stride(from: 0, to: image.height, by: side) {
        for left in stride(from: 0, to: image.width, by: side) {
            let cols = min(side, image.width - left), rows = min(side, image.height - top)
            planar.withUnsafeMutableBytes { out in
                out.initializeMemory(as: UInt8.self, repeating: 0)
                TileFormat.split(source.data + top * source.rowBytes + left * pixelSize, rowBytes: source.rowBytes,
                                 into: out.baseAddress!, pixelSize: pixelSize, width: cols, height: rows)
            }
            if planar.allSatisfy({ $0 == 0 }) { continue }

            let written = Int(lzf_compress(planar, UInt32(tileBytes), &packed, UInt32(packed.count)))
            let flag: TileFormat.Flag = written > 0 ? .lzf : .raw
            if flag == .raw {
                planar.withUnsafeMutableBytes { src in
                    tile.withUnsafeMutableBytes { dst in
                        TileFormat.interleave(src.baseAddress!, into: dst.baseAddress!, rowBytes: side * pixelSize,
                                              pixelSize: pixelSize, width: side, height: side)
                    }
                }
            }
            let payload = flag == .lzf ? packed[..<written] : tile[...]
            body.append(contentsOf: Array("\(left),\(top),LZF,\(payload.count + 1)\n".utf8))
            body.append(flag.rawValue)
            body.append(contentsOf: payload)
            tiles += 1
        }
    }
    var data = TileFormat.header(tiles: tiles, pixelSize: pixelSize)
    data.append(body)
    return data
}
