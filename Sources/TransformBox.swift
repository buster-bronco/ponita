import SwiftUI

/// where lifted pixels go: a rectangle in image pixels plus mirroring
struct TransformBox: Equatable {
    var rect: CGRect
    var flipX = false
    var flipY = false

    enum Side { case min, max }

    /// what a touch grabbed: the whole box, or the sides a handle moves
    /// a corner moves one side on each axis, an edge handle one side on its axis
    enum Handle: Equatable {
        case body
        case resize(x: Side?, y: Side?)
    }

    static let handles: [Handle] = [
        .resize(x: .min, y: .min), .resize(x: nil, y: .min), .resize(x: .max, y: .min),
        .resize(x: .max, y: nil), .resize(x: .max, y: .max), .resize(x: nil, y: .max),
        .resize(x: .min, y: .max), .resize(x: .min, y: nil),
    ]

    /// where a resize handle sits; the centre for the body
    func point(of handle: Handle) -> CGPoint {
        guard case .resize(let x, let y) = handle else { return CGPoint(x: rect.midX, y: rect.midY) }
        return CGPoint(x: x == .min ? rect.minX : x == .max ? rect.maxX : rect.midX,
                       y: y == .min ? rect.minY : y == .max ? rect.maxY : rect.midY)
    }

    /// the nearest handle within `tolerance` of `p`, else the body if `p` is inside, else nil
    func handle(at p: CGPoint, tolerance: CGFloat) -> Handle? {
        let distances = Self.handles.map { handle in
            let q = point(of: handle)
            return (handle, hypot(q.x - p.x, q.y - p.y))
        }
        if let (nearest, distance) = distances.min(by: { $0.1 < $1.1 }), distance <= tolerance {
            return nearest
        }
        return rect.contains(p) ? .body : nil
    }

    /// moves `handle` by `delta`; a locked axis keeps its size, and both locked scales uniformly
    /// sides stop 1 px short of the opposite side instead of crossing it
    mutating func drag(_ handle: Handle, by delta: CGSize, lockWidth: Bool, lockHeight: Bool) {
        guard case .resize(let x, let y) = handle else {
            rect = rect.offsetBy(dx: delta.width, dy: delta.height)
            return
        }
        if lockWidth && lockHeight {
            // the handle's extent and drag on each axis it moves, positive away from the anchored side
            let w = rect.width, h = rect.height
            let ux: CGFloat = x == nil ? 0 : w, uy: CGFloat = y == nil ? 0 : h
            let dx = x == .min ? -delta.width : x == .max ? delta.width : 0
            let dy = y == .min ? -delta.height : y == .max ? delta.height : 0
            // a corner projects the drag onto its diagonal, so drifting off it stays smooth
            let s = max((ux * (ux + dx) + uy * (uy + dy)) / (ux * ux + uy * uy), 1 / min(w, h))
            let width = w * s, height = h * s
            // anchored at the opposite side, or centred on an axis the handle doesn't move
            rect = CGRect(x: x == .min ? rect.maxX - width : x == .max ? rect.minX : rect.midX - width / 2,
                          y: y == .min ? rect.maxY - height : y == .max ? rect.minY : rect.midY - height / 2,
                          width: width, height: height)
            return
        }
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if !lockWidth {
            switch x {
            case .min: minX = min(minX + delta.width, maxX - 1)
            case .max: maxX = max(maxX + delta.width, minX + 1)
            case nil: break
            }
        }
        if !lockHeight {
            switch y {
            case .min: minY = min(minY + delta.height, maxY - 1)
            case .max: maxY = max(maxY + delta.height, minY + 1)
            case nil: break
            }
        }
        rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// takes points in `original` to where they land in the box, flips included
    func mapping(from original: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: rect.width / original.width * (flipX ? -1 : 1),
                      y: rect.height / original.height * (flipY ? -1 : 1))
            .translatedBy(x: -original.midX, y: -original.midY)
    }
}

/// a transform in progress: the lifted pixels float on `surface` until apply or cancel
@MainActor
struct TransformSession {
    let surface: PaintSurface
    /// where the pixels were lifted from
    let original: CGRect
    /// the surface's pixels before the lift
    let start: CGImage
    /// puts the lifted pixels back
    let before: PixelTile
    /// the selection area before the transform
    let area: CGPath
    /// the handle being dragged, the box when the touch began, and where it began
    var drag: (handle: TransformBox.Handle, start: TransformBox, from: CGPoint)?

    /// the selection area carried along with the pixels
    var movedArea: CGPath? {
        guard var mapping = surface.floating?.box.mapping(from: original) else { return nil }
        return area.copy(using: &mapping)
    }
}

/// the box outline and its resize handles, drawn in canvas space like `SelectionOutline`
struct TransformOverlay: View {
    let box: TransformBox
    let imageSize: CGSize
    /// canvas zoom, divided out so handles keep their size on screen
    let zoom: CGFloat

    var body: some View {
        Canvas { context, size in
            guard imageSize.width > 0, imageSize.height > 0 else { return }
            let scale = CGAffineTransform(scaleX: size.width / imageSize.width,
                                          y: size.height / imageSize.height)
            let line = 1 / zoom
            let outline = Path(box.rect.applying(scale))
            context.stroke(outline, with: .color(.black), lineWidth: line * 3)
            context.stroke(outline, with: .color(.white), lineWidth: line)

            let radius = 6 / zoom
            for handle in TransformBox.handles {
                let center = box.point(of: handle).applying(scale)
                let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                 width: radius * 2, height: radius * 2))
                context.fill(dot, with: .color(.white))
                context.stroke(dot, with: .color(.black), lineWidth: line)
            }
        }
        .allowsHitTesting(false)
    }
}
