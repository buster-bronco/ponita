import SwiftUI
import KraKit

struct CanvasView: View {
    let url: URL
    @State private var image: UIImage?
    @State private var message = "Loading…"

    // committed
    @State private var zoom: CGFloat = 1.0

    // in flight
    @GestureState private var liveZoom: CGFloat = 1.0


    private var navigate : some Gesture {
        let pinch = MagnifyGesture()
            .updating($liveZoom) { v , state, _ in state = v.magnification}
            .onEnded({ zoom *= $0.magnification })
        return pinch;
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom * liveZoom)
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
