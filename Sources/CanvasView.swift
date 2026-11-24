import SwiftUI
import KraKit

struct CanvasView: View {
    @State private var showingLayers = false

    let url: URL // currently open file
    @State private var document: Document?
    @State private var message = "Loading…"

    // painting
    /// Presets with this session's size/opacity tweaks, like Krita's
    /// "temporarily save tweaks to presets"; not saved to disk.
    @State private var brushes = BrushLibrary.builtIn
    @State private var brushID = BrushLibrary.builtIn[0].id
    private var brush: Brush { brushes.first { $0.id == brushID } ?? .fallback }
    @State private var showingBrushes = false
    @State private var erasing = false
    /// The layer the current stroke is painting on; nil while not painting.
    @State private var strokeTarget: PaintSurface?
    /// On-screen size of the canvas before zoom/rotate/pan.
    @State private var viewSize: CGSize = .zero

    // navigation
    @State private var transform = ViewTransform()
    /// Size of the area the canvas is centered in.
    @State private var containerSize: CGSize = .zero

    let minSize: CGFloat = 0.25

    /// Fit size × minSize up to one image pixel spanning ~32 points.
    private var zoomLimits: ClosedRange<CGFloat> {
        guard let document, viewSize.width > 0 else { return minSize...32 }
        return minSize...max(1, 32 * document.stack.size.width / viewSize.width)
    }

    /// A point in the container's local space, relative to its center.
    private func fromCenter(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - containerSize.width / 2, y: p.y - containerSize.height / 2)
    }

    private func navigate(_ change: (inout ViewTransform) -> Void) {
        change(&transform)
        transform.clamp(canvas: viewSize, view: containerSize)
    }

    var body: some View {
        Group {
            if let document {
                canvas(document)
            } else {
                Text(message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            containerSize = $0
            navigate { _ in }
        }
        .contentShape(Rectangle())
        .navigationTitle(url.deletingPathExtension().lastPathComponent)
        .toolbar {
            if let document {
                Button("Undo", systemImage: "arrow.uturn.backward") { document.undo() }
                    .keyboardShortcut("z")
                    // mid-stroke, undo would swap pixels under the brush
                    .disabled(!document.canUndo || strokeTarget != nil)
                    .accessibilityLabel(["Undo", document.undoName].compactMap(\.self).joined(separator: " "))
                Button("Redo", systemImage: "arrow.uturn.forward") { document.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!document.canRedo || strokeTarget != nil)
                    .accessibilityLabel(["Redo", document.redoName].compactMap(\.self).joined(separator: " "))
            }
            Button("Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
                withAnimation(.snappy) { transform = ViewTransform() }
            }
            Button("Brush", systemImage: "paintbrush.pointed") { showingBrushes.toggle() }
                .popover(isPresented: $showingBrushes) {
                    BrushList(brushes: $brushes, selection: $brushID)
                        .frame(minWidth: 500, minHeight: 400)
                        .presentationCompactAdaptation(.popover)
                }
            Button("Eraser", systemImage: erasing ? "eraser.fill" : "eraser") { erasing.toggle() }
            Button("Layers", systemImage: "square.3.layers.3d") { showingLayers.toggle() }
                .popover(isPresented: $showingLayers) {
                    if let document {
                        LayerList(fillColor: brush.color)
                            .environment(document)
                            .frame(minWidth: 500, minHeight: 600)
                            .presentationCompactAdaptation(.popover)
                    }
                }
        }
        .navigationBarTitleDisplayMode(.inline)
        .gesture(FingerPanGesture { d in navigate { $0.pan(by: d) } })
        .gesture(FingerPinchGesture { factor, at in
            navigate { $0.zoom(by: factor, about: fromCenter(at), limits: zoomLimits) }
        })
        .gesture(FingerRotateGesture { delta, at in
            navigate { $0.rotate(by: delta, about: fromCenter(at)) }
        })
        .task(id: url) { load() }
    }

    private func canvas(_ document: Document) -> some View {
        let stack = document.stack
        return ZStack {
            Checkerboard()
            // Isolated, so blend modes and inherit alpha don't reach the checkerboard.
            LayerStackView(layers: stack.layers, stack: stack)
                .compositingGroup()
        }
        .aspectRatio(stack.size, contentMode: .fit)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewSize = $0 }
        // Before the effects, so stroke points land in untransformed canvas space.
        .gesture(StrokeGesture(
            toPixels: { p in
                guard viewSize.width > 0, viewSize.height > 0 else { return p }
                return CGPoint(x: p.x * stack.size.width / viewSize.width,
                               y: p.y * stack.size.height / viewSize.height)
            },
            onBegin: {
                strokeTarget = document.stack.paintTarget(for: document.selection)
                strokeTarget?.begin(at: $0, brush: brush, erasing: erasing,
                                    alphaLocked: document.stack.alphaLocked(document.selection))
            },
            onExtend: { strokeTarget?.extend(to: $0) },
            onEnd: {
                // a cancelled stroke stays painted too, so it's recorded the same way
                if let surface = strokeTarget, let tile = surface.end() {
                    document.record(StrokeEdit(surface: surface, tile: tile))
                }
                strokeTarget = nil
            }))
        .rotationEffect(transform.angle)
        .scaleEffect(transform.zoom)
        .offset(transform.pan)
    }

    private func load() {
        do {
            let stack = try LayerStack(KraArchive(url: url))
            document = Document(stack: stack, selection: stack.layers.selectedID)
        } catch {
            message = "Couldn't open: \(error)"
        }
    }
}

/// Transparency backdrop, like Krita's, so erased areas are visible.
private struct Checkerboard: View {
    var cell: CGFloat = 12

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            var dark = Path()
            for row in 0..<Int((size.height / cell).rounded(.up)) {
                for col in 0..<Int((size.width / cell).rounded(.up)) where (row + col).isMultiple(of: 2) {
                    dark.addRect(CGRect(x: CGFloat(col) * cell, y: CGFloat(row) * cell,
                                        width: cell, height: cell))
                }
            }
            context.fill(dark, with: .color(Color(white: 0.85)))
        }
    }
}
