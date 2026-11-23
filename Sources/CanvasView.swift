import SwiftUI
import KraKit

struct CanvasView: View {
    let url: URL
    @State private var image: UIImage?
    @State private var message = "Loading…"

    // committed
    @State private var zoom: CGFloat = 1.0
    @State private var angle: Angle = .zero
    @State private var pan: CGSize = .zero

    // in flight
    @GestureState private var liveZoom: CGFloat = 1.0
    @GestureState private var liveAngle: Angle = .zero
    @GestureState private var livePan: CGSize = .zero


    private var navigate : some Gesture {
        let pinch = MagnifyGesture()
            .updating($liveZoom) { v , state, _ in state = v.magnification}
            .onEnded({ zoom *= $0.magnification })
        let rotate = RotateGesture()
            .updating($liveAngle) { v, state, _ in state = v.rotation }
            .onEnded { angle += $0.rotation }
        let drag = DragGesture()
            .updating($livePan) { v, state, _ in state = v.translation}
            .onEnded { 
                pan.width += $0.translation.width; 
                pan.height += $0.translation.height
            }

        return pinch.simultaneously(with: rotate).simultaneously(with: drag);
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .rotationEffect(angle+liveAngle)
                    .scaleEffect(zoom * liveZoom)
                    .offset(x : pan.width + livePan.width, y : pan.height + livePan.height)
            } else {
                Text(message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .navigationTitle(url.deletingPathExtension().lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .gesture(navigate)
        .task(id: url) { load() }
    }

    private func load() {
        do {
            let kra = try KraArchive(url: url)
            image = UIImage(data: try kra.data(at: "mergedimage.png"))
        } catch {
            message = "Couldn't open: \(error)"
        }
    }
}
