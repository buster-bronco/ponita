import SwiftUI
import KraKit

struct CanvasView: View {
    @State private var selectedLayer: Layer.ID?
    @State private var showingLayers = false

    let url: URL
    @State private var stack: LayerStack?
    @State private var message = "Loading…"

    // painting
    private let brush = Brush.mainStay
    @State private var erasing = false
    /// The layer the current stroke is painting on; nil while not painting.
    @State private var strokeTarget: PaintSurface?
    /// On-screen size of the canvas before zoom/rotate/pan.
    @State private var viewSize: CGSize = .zero

    // committed
    @State private var zoom: CGFloat = 1.0
    @State private var angle: Angle = .zero
    @State private var pan: CGSize = .zero

    // in flight
    @GestureState private var liveZoom: CGFloat = 1.0
    @GestureState private var liveAngle: Angle = .zero
    @State private var livePan: CGSize = .zero

    /// Pinch and rotate. Panning is `FingerPanGesture`, which ignores the pencil.
    private var navigate: some Gesture {
        let pinch = MagnifyGesture()
            .updating($liveZoom) { v, state, _ in state = v.magnification }
            .onEnded { zoom *= $0.magnification }
        let rotate = RotateGesture()
            .updating($liveAngle) { v, state, _ in state = v.rotation }
            .onEnded { angle += $0.rotation }

        return pinch.simultaneously(with: rotate)
    }

    private var fingerPan: FingerPanGesture {
        FingerPanGesture(
            onChange: { livePan = $0 },
            onEnd: {
                pan.width += $0.width
                pan.height += $0.height
                livePan = .zero
            })
    }

    var body: some View {
        Group {
            if let stack {
                canvas(stack)
            } else {
                Text(message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .navigationTitle(url.deletingPathExtension().lastPathComponent)
        .toolbar {
            Button("Eraser", systemImage: erasing ? "eraser.fill" : "eraser") { erasing.toggle() }
            Button("Layers", systemImage: "square.3.layers.3d") { showingLayers.toggle() }
                .popover(isPresented: $showingLayers) {
                    LayerList(layers: stack?.layers ?? [], selection: $selectedLayer)
                        .frame(minWidth: 320, minHeight: 400)
                        .presentationCompactAdaptation(.popover)
                }
        }
        .navigationBarTitleDisplayMode(.inline)
        .gesture(fingerPan)
        .simultaneousGesture(navigate)
        .task(id: url) { load() }
    }

    private func canvas(_ stack: LayerStack) -> some View {
        ZStack {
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
                strokeTarget = stack.paintTarget(for: selectedLayer)
                strokeTarget?.begin(at: $0, brush: brush, erasing: erasing)
            },
            onExtend: { strokeTarget?.extend(to: $0) },
            onEnd: {
                strokeTarget?.end()
                strokeTarget = nil
            }))
        .rotationEffect(angle + liveAngle)
        .scaleEffect(zoom * liveZoom)
        .offset(x: pan.width + livePan.width, y: pan.height + livePan.height)
    }

    private func load() {
        do {
            let stack = try LayerStack(KraArchive(url: url))
            self.stack = stack
            selectedLayer = stack.layers.selectedID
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
