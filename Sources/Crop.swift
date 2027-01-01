import KraKit
import SwiftUI
import os

/// a canvas resize being set up; nothing changes until it's applied
struct CropSession {
    let canvas: CGRect
    /// the new canvas in the current one's pixels, whole pixels overlapping it
    private(set) var rect: CGRect
    /// the handle being dragged, the rect when the touch began, and where it began
    private var drag: (handle: TransformBox.Handle, start: CGRect, from: CGPoint)?
    /// what typed sizes grow around and keep to, set by everything but typing
    private var center: CGPoint
    private var aspect: CGFloat

    init(canvas: CGSize) {
        self.canvas = CGRect(origin: .zero, size: canvas)
        rect = self.canvas
        center = CGPoint(x: rect.midX, y: rect.midY)
        aspect = rect.width / rect.height
    }

    mutating func beginDrag(at point: CGPoint, tolerance: CGFloat) {
        drag = TransformBox(rect: rect).handle(at: point, tolerance: tolerance).map { ($0, rect, point) }
    }

    mutating func drag(to point: CGPoint, lockAspect: Bool) {
        guard let drag else { return }
        var box = TransformBox(rect: drag.start)
        box.drag(drag.handle, by: CGSize(width: point.x - drag.from.x, height: point.y - drag.from.y),
                 lockWidth: lockAspect, lockHeight: lockAspect)
        let width = max(1, box.rect.width.rounded())
        let height = max(1, lockAspect ? (width / aspect).rounded() : box.rect.height.rounded())
        // the side across from the handle stays put, the middle on an axis the handle doesn't move
        var x = (box.rect.midX - width / 2).rounded(), y = (box.rect.midY - height / 2).rounded()
        if case .resize(let sideX, let sideY) = drag.handle {
            if let sideX { x = sideX == .min ? drag.start.maxX - width : drag.start.minX }
            if let sideY { y = sideY == .min ? drag.start.maxY - height : drag.start.minY }
        }
        let snapped = CGRect(x: x, y: y, width: width, height: height)
        if drag.handle == .body {
            rect = overlapping(snapped)
        } else if !snapped.intersection(canvas).isEmpty {
            rect = snapped
        }
        settle(keepingAspect: lockAspect)
    }

    mutating func endDrag() { drag = nil }

    mutating func fit(_ area: CGRect) {
        let area = area.integral.intersection(canvas)
        guard !area.isEmpty else { return }
        rect = area
        settle(keepingAspect: false)
    }

    /// resizes around the centre; a locked aspect sets the other side too
    mutating func type(width: Int? = nil, height: Int? = nil, lockAspect: Bool) {
        var size = rect.size
        if let width {
            size.width = CGFloat(width)
            if lockAspect { size.height = max(1, (size.width / aspect).rounded()) }
        }
        if let height {
            size.height = CGFloat(height)
            if lockAspect { size.width = max(1, (size.height * aspect).rounded()) }
        }
        rect = overlapping(CGRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                                  width: size.width, height: size.height))
        if !lockAspect { aspect = size.width / size.height }
    }

    private mutating func settle(keepingAspect: Bool) {
        center = CGPoint(x: rect.midX, y: rect.midY)
        if !keepingAspect { aspect = rect.width / rect.height }
    }

    /// `rect` moved back until a pixel of it is on the canvas
    private func overlapping(_ rect: CGRect) -> CGRect {
        CGRect(x: min(max(rect.minX, canvas.minX - rect.width + 1), canvas.maxX - 1),
               y: min(max(rect.minY, canvas.minY - rect.height + 1), canvas.maxY - 1),
               width: rect.width, height: rect.height)
    }

    /// why the canvas can't be made this size, nil when it can
    @MainActor func problem(for stack: LayerStack) -> String? {
        guard rect.width > canvas.width || rect.height > canvas.height else { return nil }
        guard CanvasLimits.fits(width: Int(rect.width), height: Int(rect.height),
                                pixelSize: stack.format.bytesPerPixel) else {
            return "Too large to paint on this iPad."
        }
        let growth = rect.width * rect.height / (canvas.width * canvas.height)
        let sizes = stack.entries.values.map { CGFloat($0.byteCount) }
        // the extra pixels, and working copies of a layer on its way through
        let needed = sizes.reduce(0, +) * max(growth - 1, 0) + 3 * (sizes.max() ?? 0) * growth
        let available = os_proc_available_memory()
        // 0 where there's no limit, like the simulator
        return available > 0 && needed > CGFloat(available)
            ? "Not enough memory to make \(sizes.count) layers and frames this large." : nil
    }
}

/// the largest canvas this device paints on
enum CanvasLimits {
    private static let maxSide = 16384
    /// share of the device's memory one layer may take, leaving room for more layers, the composite and undo
    private static let memoryShare = 8

    static func fits(width: Int, height: Int, pixelSize: Int) -> Bool {
        max(width, height) <= maxSide
            && UInt64(width * height * pixelSize) <= ProcessInfo.processInfo.physicalMemory / UInt64(memoryShare)
    }
}

/// the new canvas over the current one: dark where it crops, checkered where it grows
/// drawn in screen space, over the area the canvas is centred in
struct CropOverlay: View {
    let session: CropSession
    /// image pixels to this view's points
    let toScreen: CGAffineTransform

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, _ in
                let canvas = Path(session.canvas).applying(toScreen)
                let box = Path(session.rect).applying(toScreen)
                context.drawLayer { context in
                    context.clip(to: box)
                    context.clip(to: canvas, options: .inverse)
                    if let checks = context.resolveSymbol(id: 0) { context.draw(checks, at: .zero, anchor: .topLeading) }
                }
                context.drawLayer { context in
                    context.clip(to: box, options: .inverse)
                    context.fill(canvas, with: .color(.black.opacity(0.55)))
                }
                context.stroke(box, with: .color(.black), lineWidth: 3)
                context.stroke(box, with: .color(.white), lineWidth: 1)
                for handle in TransformBox.handles {
                    let center = TransformBox(rect: session.rect).point(of: handle).applying(toScreen)
                    let dot = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    context.fill(dot, with: .color(.white))
                    context.stroke(dot, with: .color(.black), lineWidth: 1)
                }
            } symbols: {
                Checkerboard(square: 12)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .tag(0)
            }
        }
        .allowsHitTesting(false)
    }
}

/// the options row while resizing the canvas
struct CropOptions: View {
    @Binding var session: CropSession
    @Binding var lockAspect: Bool
    /// bounds of the marquee's selection
    let selection: CGRect?
    /// the size can't be applied
    let blocked: Bool
    let cancel: () -> Void
    let apply: () -> Void
    @State private var width = ""
    @State private var height = ""

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { fields; actions }
            VStack(spacing: 4) {
                HStack(spacing: 16) { fields }
                HStack(spacing: 16) { actions }
            }
        }
        .buttonStyle(.chrome)
        .onChange(of: session.rect.size, initial: true) { _, size in
            if Int(width) != Int(size.width) { width = String(Int(size.width)) }
            if Int(height) != Int(size.height) { height = String(Int(size.height)) }
        }
        .onChange(of: width) {
            guard let width = Int(width), width > 0, width != Int(session.rect.width) else { return }
            session.type(width: width, lockAspect: lockAspect)
        }
        .onChange(of: height) {
            guard let height = Int(height), height > 0, height != Int(session.rect.height) else { return }
            session.type(height: height, lockAspect: lockAspect)
        }
    }

    @ViewBuilder
    private var fields: some View {
        HStack(spacing: 8) {
            NumberField(label: "Width", text: $width, unit: "px")
            Text("×").accessibilityHidden(true)
            NumberField(label: "Height", text: $height, unit: "px")
        }
        // the sign would shrink away first
        .fixedSize()
        Toggle("Lock Aspect Ratio", systemImage: "lock", isOn: $lockAspect)
            .toggleStyle(.chrome)
            .labelStyle(.iconOnly)
    }

    @ViewBuilder
    private var actions: some View {
        Button("Crop to Selection", systemImage: "crop") { if let selection { session.fit(selection) } }
            .labelStyle(.titleAndIcon)
            .disabled(selection == nil)
        Button("Cancel", role: .cancel, action: cancel)
        Button("Apply", systemImage: "checkmark", action: apply)
            .labelStyle(.titleAndIcon)
            .fontWeight(.semibold)
            // an empty or zero field isn't the size shown
            .disabled(blocked || Int(width) != Int(session.rect.width) || Int(height) != Int(session.rect.height))
    }
}
