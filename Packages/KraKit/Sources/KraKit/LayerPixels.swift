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
                // the tile's columns and rows that land on the canvas
                let cols = (0 ..< tiles.tileWidth).clamped(to: -left ..< width - left)
                let rows = (0 ..< tiles.tileHeight).clamped(to: -top ..< height - top)
                guard !cols.isEmpty else { return }
                for row in rows {
                    let src = (row * tiles.tileWidth + cols.lowerBound) * pixelSize
                    let dst = ((top + row) * width + left + cols.lowerBound) * pixelSize
                    UnsafeMutableRawPointer(out.baseAddress! + dst)
                        .copyMemory(from: tile.baseAddress! + src, byteCount: cols.count * pixelSize)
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

    /// pixels of the paint entry named `entry`, a layer's `filename` or a keyframe's `frame`
    public func image(of entry: String, in document: KraDocument) throws -> CGImage {
        for layer in document.layers.flattened where layer.kind == .paint {
            if let keyframe = layer.keyframes?.first(where: { $0.frame == entry }) {
                return try image(of: layer, in: document, keyframe: keyframe)
            }
            if layer.filename == entry { return try image(of: layer, in: document) }
        }
        throw OpenError.missingEntry(entry)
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
    struct Tile {
        /// top-left in layer coordinates
        let x: Int
        let y: Int
        /// flag byte and payload
        let bytes: Range<Int>
    }

    let tileWidth: Int
    let tileHeight: Int
    let pixelSize: Int
    /// in file order
    let tiles: [Tile]
    private let data: [UInt8]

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

        var tiles: [Tile] = []
        for _ in 0..<count {
            guard let line = Self.line(in: self.data, from: &cursor) else {
                throw KraArchive.PixelError.malformed("tile header")
            }
            let fields = line.split(separator: ",")
            guard fields.count == 4, fields[2] == "LZF",
                  let x = Int(fields[0]), let y = Int(fields[1]), let size = Int(fields[3]),
                  size >= 1, cursor + size <= self.data.count
            else { throw KraArchive.PixelError.malformed("tile header \(line)") }
            tiles.append(Tile(x: x, y: y, bytes: cursor ..< cursor + size))
            cursor += size
        }
        self.tiles = tiles
    }

    /// `tile` as the file holds it: header line, flag and payload
    func stored(_ tile: Tile) -> Data {
        var out = Data("\(tile.x),\(tile.y),LZF,\(tile.bytes.count)\n".utf8)
        out.append(contentsOf: data[tile.bytes])
        return out
    }

    /// `tile`'s interleaved pixels into `pixels`; both buffers hold one tile
    func decode(_ tile: Tile, into pixels: inout [UInt8], planar: inout [UInt8]) throws {
        let tileBytes = tileWidth * tileHeight * pixelSize
        let payload = tile.bytes.dropFirst()
        if data[tile.bytes.lowerBound] == TileFormat.Flag.lzf.rawValue {
            let written = payload.isEmpty ? 0 : data.withUnsafeBytes { input in
                planar.withUnsafeMutableBytes { output in
                    lzf_decompress(input.baseAddress! + payload.lowerBound, UInt32(payload.count),
                                   output.baseAddress, UInt32(output.count))
                }
            }
            guard written == tileBytes else {
                throw KraArchive.PixelError.malformed("tile \(tile.x),\(tile.y) decompressed to \(written) bytes")
            }
            planar.withUnsafeMutableBytes { src in
                pixels.withUnsafeMutableBytes { dst in
                    TileFormat.interleave(src.baseAddress!, into: dst.baseAddress!, rowBytes: tileWidth * pixelSize,
                                          pixelSize: pixelSize, width: tileWidth, height: tileHeight)
                }
            }
        } else {
            guard payload.count == tileBytes else {
                throw KraArchive.PixelError.malformed("raw tile \(tile.x),\(tile.y) is \(payload.count) bytes")
            }
            pixels.replaceSubrange(0..<tileBytes, with: data[payload])
        }
    }

    /// calls `body` with each tile's top-left in layer coordinates and its interleaved pixels
    func forEachTile(_ body: (Int, Int, UnsafeBufferPointer<UInt8>) throws -> Void) throws {
        let tileBytes = tileWidth * tileHeight * pixelSize
        var planar = [UInt8](repeating: 0, count: tileBytes)
        var pixels = [UInt8](repeating: 0, count: tileBytes)
        for tile in tiles {
            try decode(tile, into: &pixels, planar: &planar)
            try pixels.withUnsafeBufferPointer { try body(tile.x, tile.y, $0) }
        }
    }

    private static func line(in data: [UInt8], from cursor: inout Int) -> String? {
        guard let end = data[cursor...].firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        defer { cursor = end + 1 }
        return String(decoding: data[cursor..<end], as: UTF8.self)
    }
}

/// the stored entry a rewritten one is merged with, so unchanged pixels keep their stored bytes
struct Baseline {
    let tiles: TiledData
    /// the stored entry's layer offset
    let x: Int
    let y: Int
    /// one stored pixel, filling the entry outside its tiles
    let defaultPixel: [UInt8]
    /// per canvas pixel, rows top to bottom: 1 where the snapshot differs from the stored entry as it loads
    let changed: [UInt8]

    /// nil when `stored` can't be drawn in `snapshot`'s layout
    init?(tiles: TiledData, x: Int, y: Int, defaultPixel: [UInt8], stored: CGImage, like snapshot: CGImage) {
        let width = snapshot.width, height = snapshot.height
        guard stored.width == width, stored.height == height, tiles.tileWidth == TileFormat.side,
              tiles.tileHeight == TileFormat.side
        else { return nil }

        // the stored entry in the snapshot's pixel layout
        let loaded: Data
        let loadedRow: Int
        let surface = SurfaceFormat(of: snapshot)
        if snapshot.bitmapInfo.rawValue == surface.bitmapInfo, snapshot.bitsPerPixel == 8 * surface.bytesPerPixel {
            guard let context = surface.load(stored, bytesPerRow: snapshot.bytesPerRow), let data = context.data
            else { return nil }
            loaded = Data(bytes: data, count: context.bytesPerRow * height)
            loadedRow = context.bytesPerRow
        } else {
            guard let format = vImage_CGImageFormat(cgImage: snapshot),
                  let buffer = try? vImage_Buffer(cgImage: stored, format: format)
            else { return nil }
            defer { buffer.free() }
            loaded = Data(bytes: buffer.data, count: buffer.rowBytes * height)
            loadedRow = buffer.rowBytes
        }

        let pixel = snapshot.bitsPerPixel / 8, shownRow = snapshot.bytesPerRow
        guard let shown = snapshot.dataProvider?.data as Data?,
              shown.count >= shownRow * (height - 1) + width * pixel,
              loaded.count >= loadedRow * (height - 1) + width * pixel
        else { return nil }
        var changed = [UInt8](repeating: 0, count: width * height)
        shown.withUnsafeBytes { a in
            loaded.withUnsafeBytes { b in
                for y in 0..<height {
                    let now = a.baseAddress! + y * shownRow, before = b.baseAddress! + y * loadedRow
                    guard memcmp(now, before, width * pixel) != 0 else { continue }
                    for x in 0..<width where memcmp(now + x * pixel, before + x * pixel, pixel) != 0 {
                        changed[y * width + x] = 1
                    }
                }
            }
        }

        self.tiles = tiles
        self.x = x
        self.y = y
        self.defaultPixel = defaultPixel
        self.changed = changed
    }
}

/// tiled layer entry in `format` and `space`, unpremultiplied
/// with a `baseline`, only its changed pixels are taken from the image: the rest keep their stored bytes,
/// and so does everything outside the canvas
func tiledData(of image: CGImage, in space: CGColorSpace, format: PixelFormat, baseline: Baseline? = nil) -> Data? {
    guard let cgFormat = format.imageFormat(in: space),
          var source = try? vImage_Buffer(cgImage: image, format: cgFormat)
    else { return nil }
    defer { source.free() }
    format.swapRedBlue(&source)

    let width = image.width, height = image.height
    let pixelSize = format.pixelSize
    let side = TileFormat.side, tileBytes = side * side * pixelSize
    let offsetX = baseline?.x ?? 0, offsetY = baseline?.y ?? 0
    let fill = baseline?.defaultPixel ?? [UInt8](repeating: 0, count: pixelSize)
    let blank = [UInt8]((0 ..< side * side).flatMap { _ in fill })
    // stored tiles in file order, then the rest of the grid under the canvas
    var cells: [(x: Int, y: Int, stored: TiledData.Tile?)] = (baseline?.tiles.tiles ?? []).map { ($0.x, $0.y, $0) }
    let stored = Set(cells.map { [$0.x, $0.y] })
    func gridStart(_ v: Int) -> Int { Int((Double(v) / Double(side)).rounded(.down)) * side }
    for y in stride(from: gridStart(-offsetY), to: height - offsetY, by: side) {
        for x in stride(from: gridStart(-offsetX), to: width - offsetX, by: side) where !stored.contains([x, y]) {
            cells.append((x, y, nil))
        }
    }

    var planar = [UInt8](repeating: 0, count: tileBytes)
    var tile = [UInt8](repeating: 0, count: tileBytes)
    var packed = [UInt8](repeating: 0, count: tileBytes - 1)
    var body = Data()
    var tiles = 0
    for cell in cells {
        let left = cell.x + offsetX, top = cell.y + offsetY
        // the tile's columns and rows that land on the canvas
        let cols = (0 ..< side).clamped(to: -left ..< width - left)
        let rows = (0 ..< side).clamped(to: -top ..< height - top)
        // every pixel of an entry with nothing stored is new
        let touched = rows.contains { row in
            guard let mask = baseline?.changed else { return true }
            return mask.withUnsafeBytes {
                memchr($0.baseAddress! + (top + row) * width + left + cols.lowerBound, 1, cols.count) != nil
            }
        }
        guard touched else {
            if let kept = cell.stored, let baseline {
                body.append(baseline.tiles.stored(kept))
                tiles += 1
            }
            continue
        }

        if let kept = cell.stored, let baseline {
            guard (try? baseline.tiles.decode(kept, into: &tile, planar: &planar)) != nil else { return nil }
        } else {
            tile = blank
        }
        tile.withUnsafeMutableBytes { out in
            for row in rows {
                let from = source.data + (top + row) * source.rowBytes + left * pixelSize
                let to = out.baseAddress! + row * side * pixelSize
                guard let mask = baseline?.changed else {
                    (to + cols.lowerBound * pixelSize)
                        .copyMemory(from: from + cols.lowerBound * pixelSize, byteCount: cols.count * pixelSize)
                    continue
                }
                for col in cols where mask[(top + row) * width + left + col] != 0 {
                    (to + col * pixelSize).copyMemory(from: from + col * pixelSize, byteCount: pixelSize)
                }
            }
        }
        if cell.stored == nil, tile == blank { continue }

        tile.withUnsafeBytes { src in
            planar.withUnsafeMutableBytes { out in
                TileFormat.split(src.baseAddress!, rowBytes: side * pixelSize, into: out.baseAddress!,
                                 pixelSize: pixelSize, width: side, height: side)
            }
        }
        let written = Int(lzf_compress(planar, UInt32(tileBytes), &packed, UInt32(packed.count)))
        let flag: TileFormat.Flag = written > 0 ? .lzf : .raw
        let payload = flag == .lzf ? packed[..<written] : tile[...]
        body.append(contentsOf: Array("\(cell.x),\(cell.y),LZF,\(payload.count + 1)\n".utf8))
        body.append(flag.rawValue)
        body.append(contentsOf: payload)
        tiles += 1
    }
    var data = TileFormat.header(tiles: tiles, pixelSize: pixelSize)
    data.append(body)
    return data
}
