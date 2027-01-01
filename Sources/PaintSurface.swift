import BlendKit
import BrushKit
import CoreGraphics
import CoreImage
import FillKit
import KraKit
import Metal
import Observation

/// One input point of a stroke, already in image pixel coordinates.
struct StrokeSample {
    var point: CGPoint
    /// 0…1
    var pressure: CGFloat
    /// degrees the pencil leans from upright, toward the screen's right and toward its bottom
    var tilt: CGVector
}

/// A rectangle of a surface's pixels, rows top to bottom, in the surface's own format
struct PixelTile {
    /// whole pixels, top-left origin
    let rect: CGRect
    var bytes: [UInt8]

    var isClear: Bool {
        bytes.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return true }
            return bytes[0] == 0 && memcmp(start, start + 1, bytes.count - 1) == 0
        }
    }
}

extension CGRect {
    /// the parts of this rect outside `inner`, as up to four rects that don't overlap
    func strips(around inner: CGRect) -> [CGRect] {
        let inner = intersection(inner)
        guard !inner.isEmpty else { return [self] }
        return [
            CGRect(x: minX, y: minY, width: width, height: inner.minY - minY),
            CGRect(x: minX, y: inner.maxY, width: width, height: maxY - inner.maxY),
            CGRect(x: minX, y: inner.minY, width: inner.minX - minX, height: inner.height),
            CGRect(x: inner.maxX, y: inner.minY, width: maxX - inner.maxX, height: inner.height),
        ].filter { !$0.isEmpty }
    }
}

/// A single editable bitmap the brush paints into.
/// Coordinates are image pixels with a top-left origin.
@Observable @MainActor
final class PaintSurface {
    /// What the view displays; refreshed after each batch of dabs.
    private(set) var snapshot: CGImage
    private(set) var size: CGSize
    /// lifted pixels shown over the surface while they're being transformed
    var floating: Floating?

    struct Floating {
        let image: CGImage
        var box: TransformBox
    }

    /// paint shown blended over the surface before it lands, like a gradient mid-drag
    var preview: Preview? {
        didSet {
            let area = (oldValue?.rect ?? .null).union(preview?.rect ?? .null)
            if !area.isNull { markChanged(area) }
        }
    }

    struct Preview {
        /// canvas-sized, in Core Image's bottom-left space
        let source: CIImage
        let mode: BlendMode
        let opacity: Float
        let alphaLocked: Bool
        /// the selection as a grey mask in Core Image's space; nil paints everywhere
        let mask: CIImage?
        /// the pixels it can cover, top-left image coordinates
        let rect: CGRect
    }

    let format: SurfaceFormat
    /// counts pixel changes
    private(set) var revision = 0
    /// the area each recent revision changed
    @ObservationIgnored private var damage: [(revision: Int, rect: CGRect)] = []
    @ObservationIgnored private var context: CGContext
    /// the pixels as the GPU reads them, sharing the bitmap's memory; nil without a GPU
    @ObservationIgnored private(set) var texture: MTLTexture?
    @ObservationIgnored private var stroke: Stroke?
    /// coverage of the stroke underway, shared by every surface
    private static var buffer = StrokeBuffer(width: 0, height: 0)

    private struct Stroke {
        let brush: Brush
        /// radians the canvas is shown turned, clockwise
        let canvasRotation: CGFloat
        /// red, green and blue in the surface's colour space
        let color: SIMD3<Float>
        /// the brush's opacity times the colour's alpha
        let opacity: Float
        let erasing: Bool
        /// Only recolour pixels that are already there, keeping their alpha.
        let alphaLocked: Bool
        /// dabs only land inside this, like the marquee's selection
        let clip: CGPath?
        /// pixels as they were when the stroke began
        let before: CGImage
        /// bounds of the dabs stamped since the surface was last redrawn
        var pending: CGRect = .null
        /// the pen-down sample
        let start: StrokeSample
        var last: StrokeSample
        /// the sample the last dab was stamped from, nil before the first
        var lastDab: StrokeSample?
        /// where the next dab is due
        var dabs: DabWalk
        /// grain pixels the brush's texture is shifted by in this stroke
        let textureOffset: (x: Int, y: Int)
    }

    /// paints at the image depth and in its colour space
    convenience init?(image: CGImage) {
        self.init(image: image, format: SurfaceFormat(of: image))
    }

    init?(image: CGImage, format: SurfaceFormat) {
        guard let (context, texture) = Self.bitmap(width: image.width, height: image.height, format: format)
        else { return nil }
        context.saveGState()
        // back to bottom-left for the image to land upright
        context.concatenate(context.ctm.inverted())
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.restoreGState()

        guard let snapshot = context.makeImage() else { return nil }
        self.format = format
        self.context = context
        self.snapshot = snapshot
        self.size = CGSize(width: image.width, height: image.height)
        self.texture = texture
    }

    /// a transparent bitmap drawn to in top-left image coordinates, and the texture sharing its memory
    private static func bitmap(width: Int, height: Int, format: SurfaceFormat)
        -> (context: CGContext, texture: MTLTexture?)? {
        let pixels = pixels(width: width, height: height, format: format)
        guard let context = pixels.map({ format.context(width: width, height: height,
                                                        data: $0.buffer.contents(), bytesPerRow: $0.bytesPerRow) })
                ?? format.context(width: width, height: height)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return (context, pixels?.texture)
    }

    private static let device = MTLCreateSystemDefaultDevice()

    /// page-aligned memory a texture can share with the bitmap; nil without a GPU, and in the
    /// simulator, which only makes textures over GPU-only memory
    private static func pixels(width: Int, height: Int, format: SurfaceFormat)
        -> (buffer: MTLBuffer, bytesPerRow: Int, texture: MTLTexture)? {
        #if targetEnvironment(simulator)
        return nil
        #else
        let pixelFormat: MTLPixelFormat = switch (format.bitsPerComponent, format.isFloat) {
        case (32, _): .rgba32Float
        case (16, true): .rgba16Float
        case (16, false): .rgba16Unorm
        default: .rgba8Unorm
        }
        guard let device, width > 0, height > 0 else { return nil }
        let alignment = device.minimumLinearTextureAlignment(for: pixelFormat)
        let bytesPerRow = (width * format.bytesPerPixel + alignment - 1) / alignment * alignment
        let page = Int(getpagesize())
        let length = (bytesPerRow * height + page - 1) / page * page
        // anonymous pages start zeroed, so the layer starts transparent
        let memory = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let memory, memory != MAP_FAILED else { return nil }
        guard let buffer = device.makeBuffer(bytesNoCopy: memory, length: length, options: .storageModeShared,
                                             deallocator: { memory, length in munmap(memory, length) })
        else {
            munmap(memory, length)
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = buffer.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: bytesPerRow)
        else { return nil }
        return (buffer, bytesPerRow, texture)
        #endif
    }

    /// fully transparent, for a new layer
    convenience init?(size: CGSize, format: SurfaceFormat) {
        guard let image = format.context(width: Int(size.width), height: Int(size.height))?.makeImage()
        else { return nil }
        self.init(image: image, format: format)
    }

    /// memory the pixels take
    var byteCount: Int { context.bytesPerRow * context.height }

    // MARK: Stroke API

    /// `canvasRotation` is the radians the canvas is shown turned, clockwise
    func begin(at sample: StrokeSample, brush: Brush, canvasRotation: CGFloat, color: CGColor, erasing: Bool,
               alphaLocked: Bool = false, clip: CGPath? = nil) {
        // Erasing only changes alpha, so with alpha locked it does nothing (as in Krita).
        guard !(erasing && alphaLocked), let components = encoded(color) else { return }

        let width = Int(size.width), height = Int(size.height)
        if Self.buffer.width == width, Self.buffer.height == height {
            Self.buffer.clear()
        } else {
            Self.buffer = StrokeBuffer(width: width, height: height)
        }
        var stroke = Stroke(brush: brush, canvasRotation: canvasRotation,
                            color: SIMD3(components.x, components.y, components.z),
                            opacity: Float(brush.opacity) * components.w,
                            erasing: erasing, alphaLocked: alphaLocked, clip: clip, before: snapshot,
                            start: sample, last: sample, dabs: DabWalk(start: sample.point),
                            textureOffset: brush.texture?.grain.strokeOffset() ?? (0, 0))
        // the first dab lands one spacing along
        let diameter = brush.diameter * brush.size.scale(for: DabInput(pressure: sample.pressure, tilt: sample.tilt))
        stroke.dabs.distances = brush.spacing.distances(for: brush.tip.turnedSize(diameter: diameter))
        self.stroke = stroke
    }

    func extend(to samples: [StrokeSample]) {
        guard var stroke, !samples.isEmpty else { return }
        for sample in samples {
            walk(from: stroke.last, to: sample, stroke: &stroke)
            stroke.last = sample
        }
        redraw(&stroke)
        self.stroke = stroke
    }

    /// the pixels the stroke covered as they were before it, or nil if it changed nothing
    func end() -> PixelTile? {
        defer { stroke = nil }
        guard var stroke else { return nil }
        // a tap paints one dab where it touched
        if stroke.lastDab == nil {
            stamp(stroke.start, stroke: &stroke)
            redraw(&stroke)
        }
        let rect = Self.buffer.dirty.intersection(stroke.clip?.boundingBoxOfPath ?? .infinite)
            .integral.intersection(CGRect(origin: .zero, size: size))
        return tile(from: stroke.before, in: rect)
    }

    // MARK: Filling

    /// paints `color` through `mask`, a coverage mask the surface's size; nil covers everything
    /// returns the pixels it covered as they were before, or nil if it changed nothing
    func fill(_ mask: Mask?, color: CGColor, opacity: CGFloat, alphaLocked: Bool, clip: CGPath?) -> PixelTile? {
        let bounds = CGRect(origin: .zero, size: size)
        var rect = bounds
        if let mask {
            guard let covered = mask.bounds else { return nil }
            rect = CGRect(x: covered.x, y: covered.y, width: covered.width, height: covered.height)
        }
        if let clip { rect = rect.intersection(clip.boundingBoxOfPath.integral) }
        rect = rect.intersection(bounds)
        guard !rect.isEmpty else { return nil }
        let before = snapshot

        context.saveGState()
        defer { context.restoreGState() }
        if let clip {
            context.addPath(clip)
            context.clip()
        }
        if let mask {
            guard let image = mask.cropped(to: PixelRect(x: Int(rect.minX), y: Int(rect.minY),
                                                         width: Int(rect.width), height: Int(rect.height))).image
            else { return nil }
            // flipped about the rect's middle, so the mask's first row lands on the rect's top
            context.translateBy(x: 0, y: rect.minY + rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.clip(to: rect, mask: image)
        }
        context.setBlendMode(alphaLocked ? .sourceAtop : .normal)
        context.setAlpha(opacity)
        context.setFillColor(stored(color))
        context.fill(rect)
        refresh(rect)
        return tile(from: before, in: rect)
    }

    /// blends `source`, a canvas-sized image in Core Image's bottom-left space, onto the pixels in `mode`
    /// returns the pixels it covered as they were before, or nil if it changed nothing
    func paint(_ source: CIImage, mode: BlendMode, opacity: CGFloat, alphaLocked: Bool, clip: CGPath?,
               compositor: Compositor) -> PixelTile? {
        let rect = (clip?.boundingBoxOfPath.integral ?? .infinite).intersection(CGRect(origin: .zero, size: size))
        guard !rect.isEmpty else { return nil }
        let before = snapshot
        let blended = Compositor.blend(source, onto: CIImage(encoded: before), mode: mode,
                                       opacity: Float(opacity), lockAlpha: alphaLocked)
        let flipped = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
        guard let image = compositor.render(blended.cropped(to: flipped)) else { return nil }

        context.saveGState()
        defer { context.restoreGState() }
        if let clip {
            context.addPath(clip)
            context.clip()
        }
        // flipped about the rect's middle, so the image's first row lands on the rect's top
        context.translateBy(x: 0, y: rect.minY + rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.setBlendMode(.copy)
        context.draw(image, in: rect)
        refresh(rect)
        return tile(from: before, in: rect)
    }

    // MARK: Moving pixels

    /// takes the pixels inside `area` off the surface
    /// returns them cropped to the area's bounds, where those bounds are, and the tile that undoes the lift
    func lift(_ area: CGPath) -> (image: CGImage, rect: CGRect, before: PixelTile)? {
        let rect = area.boundingBoxOfPath.integral.intersection(CGRect(origin: .zero, size: size))
        // a CGImage drawn upright puts its first row at the top, so the path flips to match
        var toLifted = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -rect.minX, ty: rect.maxY)
        guard !rect.isEmpty, let before = tile(from: snapshot, in: rect),
              let cropped = snapshot.cropping(to: rect),
              let clip = area.copy(using: &toLifted),
              let lifted = format.context(width: Int(rect.width), height: Int(rect.height))
        else { return nil }
        lifted.addPath(clip)
        lifted.clip()
        lifted.draw(cropped, in: CGRect(origin: .zero, size: rect.size))
        guard let image = lifted.makeImage() else { return nil }

        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(area)
        context.clip()
        context.setBlendMode(.clear)
        context.fill(rect)
        refresh(rect)
        return (image, rect, before)
    }

    /// draws `image` over the surface, scaled and flipped into `box`
    func place(_ image: CGImage, in box: TransformBox) {
        let rect = box.rect
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX, y: rect.midY)
        // images draw bottom row first, so upright needs the y axis turned back over
        context.scaleBy(x: box.flipX ? -1 : 1, y: box.flipY ? 1 : -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: -rect.width / 2, y: -rect.height / 2,
                                       width: rect.width, height: rect.height))
        // smoothing reaches a pixel past the box
        refresh(rect.insetBy(dx: -1, dy: -1))
    }

    /// a copy of `image`'s pixels in `rect`, or nil if the rect is empty
    func tile(from image: CGImage, in rect: CGRect) -> PixelTile? {
        guard !rect.isEmpty, let cropped = image.cropping(to: rect) else { return nil }

        let width = Int(rect.width), height = Int(rect.height)
        let rowBytes = width * format.bytesPerPixel
        var bytes = [UInt8](repeating: 0, count: rowBytes * height)
        let copied = bytes.withUnsafeMutableBytes { buffer in
            guard let tile = format.context(width: width, height: height, data: buffer.baseAddress, bytesPerRow: rowBytes)
            else { return false }
            // same format, size and colour space, so this is a straight byte copy
            tile.setBlendMode(.copy)
            tile.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return copied ? PixelTile(rect: rect, bytes: bytes) : nil
    }

    // MARK: Undo

    /// exchanges the tile's pixels with the surface's, so a second swap puts both back
    func swap(_ tile: inout PixelTile) {
        guard let data = context.data else { return }
        // memory rows run top to bottom, matching the tile's top-left rect
        let surface = data.assumingMemoryBound(to: UInt8.self)
        let x = Int(tile.rect.minX), y = Int(tile.rect.minY)
        let pixelBytes = format.bytesPerPixel
        let rowBytes = Int(tile.rect.width) * pixelBytes
        let height = Int(tile.rect.height)
        let temp = UnsafeMutableRawPointer.allocate(byteCount: rowBytes, alignment: pixelBytes)
        defer { temp.deallocate() }
        tile.bytes.withUnsafeMutableBytes { tileBytes in
            guard let tileStart = tileBytes.baseAddress else { return }
            for row in 0..<height {
                let surfaceRow = surface + (y + row) * context.bytesPerRow + x * pixelBytes
                let tileRow = tileStart + row * rowBytes
                temp.copyMemory(from: surfaceRow, byteCount: rowBytes)
                UnsafeMutableRawPointer(surfaceRow).copyMemory(from: tileRow, byteCount: rowBytes)
                tileRow.copyMemory(from: temp, byteCount: rowBytes)
            }
        }
        refresh(tile.rect)
    }

    // MARK: Resizing

    /// moves the pixels onto a canvas covering `rect` of this one
    /// `revealed` fills in where it's larger, in the new canvas's pixels
    /// returns the pixels left outside it, in the old canvas's, without the fully transparent tiles
    func reframe(to rect: CGRect, revealing revealed: [PixelTile]) -> [PixelTile] {
        let bounds = CGRect(origin: .zero, size: size)
        let hidden = bounds.strips(around: rect).compactMap { tile(from: snapshot, in: $0) }.filter { !$0.isClear }
        guard let (new, texture) = Self.bitmap(width: Int(rect.width), height: Int(rect.height), format: format),
              let to = new.data, let from = context.data
        else { fatalError("no memory for a \(rect.size) layer") }

        let pixelBytes = format.bytesPerPixel
        let kept = bounds.intersection(rect)
        if !kept.isEmpty {
            for y in Int(kept.minY)..<Int(kept.maxY) {
                (to + (y - Int(rect.minY)) * new.bytesPerRow + Int(kept.minX - rect.minX) * pixelBytes)
                    .copyMemory(from: from + y * context.bytesPerRow + Int(kept.minX) * pixelBytes,
                                byteCount: Int(kept.width) * pixelBytes)
            }
        }
        for tile in revealed {
            let rowBytes = Int(tile.rect.width) * pixelBytes
            tile.bytes.withUnsafeBytes { bytes in
                guard let start = bytes.baseAddress else { return }
                for row in 0..<Int(tile.rect.height) {
                    (to + (Int(tile.rect.minY) + row) * new.bytesPerRow + Int(tile.rect.minX) * pixelBytes)
                        .copyMemory(from: start + row * rowBytes, byteCount: rowBytes)
                }
            }
        }

        context = new
        self.texture = texture
        size = rect.size
        // areas in the old canvas's pixels mean nothing now
        damage.removeAll()
        refresh(CGRect(origin: .zero, size: size))
        damage.removeAll()
        return hidden
    }

    // MARK: Dabs

    /// stamps the dabs due along the segment, each after the fan its corner needs
    private func walk(from a: StrokeSample, to b: StrokeSample, stroke: inout Stroke) {
        var from = a
        while let share = stroke.dabs.next(from: from.point, to: b.point) {
            let dab = Self.mix(from, b, share)
            if let step = stroke.brush.rotation?.drawingAngle?.fanStep, let last = stroke.lastDab {
                for fan in stroke.dabs.fan(to: dab.point, step: step) {
                    stamp(Self.mix(last, dab, fan.share), angle: fan.angle, stroke: &stroke)
                }
            }
            stamp(dab, stroke: &stroke)
            from = dab
        }
    }

    /// the sample `share` of the way from `a` to `b`
    private static func mix(_ a: StrokeSample, _ b: StrokeSample, _ share: CGFloat) -> StrokeSample {
        StrokeSample(
            point: CGPoint(x: a.point.x + (b.point.x - a.point.x) * share, y: a.point.y + (b.point.y - a.point.y) * share),
            pressure: a.pressure + (b.pressure - a.pressure) * share,
            tilt: CGVector(dx: a.tilt.dx + (b.tilt.dx - a.tilt.dx) * share, dy: a.tilt.dy + (b.tilt.dy - a.tilt.dy) * share))
    }

    /// stamps one dab drawn toward `angle`, or toward where it lands from the last dab,
    /// and sets the distances to the next from its size
    private func stamp(_ sample: StrokeSample, angle: CGFloat? = nil, stroke: inout Stroke) {
        let brush = stroke.brush
        let heading = angle ?? stroke.dabs.direction(to: sample.point)
        let locked = brush.rotation?.drawingAngle?.locked == true ? stroke.dabs.firstAngle : nil
        stroke.dabs.landed(at: sample.point, angle: heading)
        stroke.lastDab = sample
        let input = DabInput(pressure: sample.pressure, tilt: sample.tilt, drawingAngle: locked ?? heading)
        let diameter = brush.diameter * brush.size.scale(for: input)
        guard brush.tip.shorterSide(diameter: diameter) >= AutoTip.smallestSide else {
            stroke.dabs.distances = .zero
            return
        }
        let turn = brush.rotation?.turn(for: input, canvasRotation: stroke.canvasRotation) ?? stroke.canvasRotation
        stroke.dabs.distances = brush.spacing.distances(for: brush.tip.turnedSize(diameter: diameter))
        stroke.dabs.turn = turn
        var tip = brush.tip
        tip.angle += turn
        var center = sample.point
        if let scatter = brush.scatter {
            let turned = tip.turnedSize(diameter: diameter)
            let reach = max(turned.width, turned.height) * scatter.scale(for: input)
            if brush.scatterAxes == [.x, .y] {
                center.x += .random(in: -1...1) * reach
                center.y += .random(in: -1...1) * reach
            } else {
                // one axis throws along the stroke or square to it
                let distance = CGFloat.random(in: -1...1) * reach
                let along = brush.scatterAxes.contains(.x)
                center.x += distance * (along ? cos(heading) : -sin(heading))
                center.y += distance * (along ? sin(heading) : cos(heading))
            }
        }
        let opacity = brush.dabOpacity.scale(for: input)
        guard opacity > 0 else { return }
        var mask = switch tip {
        case .auto(let tip): DabMask(tip: tip, diameter: diameter, center: center, seed: .random(in: .min ... .max))
        case .image(let tip): DabMask(tip: tip, diameter: diameter, center: center)
        }
        if let texture = brush.texture {
            texture.grain.apply(to: &mask, strength: texture.strength?.scale(for: input) ?? 1, offset: stroke.textureOffset)
        }
        Self.buffer.stamp(mask, opacity: opacity, flow: brush.flow.scale(for: input))
        stroke.pending = stroke.pending.union(CGRect(x: mask.x, y: mask.y, width: mask.width, height: mask.height))
    }

    /// puts back the pixels under the pending dabs, then draws the stroke so far over them
    private func redraw(_ stroke: inout Stroke) {
        let rect = stroke.pending.intersection(CGRect(origin: .zero, size: size))
        stroke.pending = .null
        guard !rect.isEmpty, let before = stroke.before.cropping(to: rect) else { return }
        let pixels = Self.buffer.pixels(in: rect, color: stroke.color, opacity: stroke.opacity)
        guard let data = pixels.withUnsafeBytes({ CFDataCreate(nil, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }),
              let provider = CGDataProvider(data: data),
              let painted = CGImage(
                width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 32, bitsPerPixel: 128,
                bytesPerRow: Int(rect.width) * 16, space: format.space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                    .union(.byteOrder32Little).union(.floatComponents),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return }

        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = .none
        // mirrors top to bottom about the rect's middle; a second pass undoes it
        let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.minY + rect.maxY)
        context.concatenate(flip)
        context.setBlendMode(.copy)
        context.draw(before, in: rect)
        if let clip = stroke.clip {
            context.concatenate(flip)
            context.addPath(clip)
            context.clip()
            context.concatenate(flip)
        }
        // Source-atop keeps the destination's alpha exactly and only tints what's there.
        context.setBlendMode(stroke.erasing ? .destinationOut
                             : stroke.alphaLocked ? .sourceAtop : .normal)
        context.draw(painted, in: rect)
        refresh(rect)
    }

    /// `color` as its gray on a gray layer
    private func stored(_ color: CGColor) -> CGColor {
        guard format.isGray, let gray = CGColorSpace(name: CGColorSpace.extendedLinearGray) else { return color }
        return color.converted(to: gray, intent: .defaultIntent, options: nil) ?? color
    }

    /// `color` as the channels the surface stores, straight alpha
    func encoded(_ color: CGColor) -> SIMD4<Float>? {
        guard let components = stored(color).converted(to: format.space, intent: .defaultIntent, options: nil)?
                  .components, components.count == 4
        else { return nil }
        return SIMD4(components.map(Float.init))
    }

    /// the area changed since `revision`, in image pixels; nil when that's further back than the surface keeps
    func changed(since revision: Int) -> CGRect? {
        guard revision != self.revision else { return .null }
        guard revision < self.revision, let oldest = damage.first, oldest.revision <= revision + 1 else { return nil }
        return damage.filter { $0.revision > revision }.reduce(CGRect.null) { $0.union($1.rect) }
    }

    /// `rect` holds every pixel that changed
    private func refresh(_ rect: CGRect) {
        markChanged(rect)
        if let image = context.makeImage() { snapshot = image }
    }

    private func markChanged(_ rect: CGRect) {
        revision += 1
        damage.append((revision, rect.integral))
        if damage.count > 32 { damage.removeFirst() }
    }
}
