import SwiftUI
import KraKit

struct CanvasView: View {
    let url: URL
    @State private var image: UIImage?
    @State private var message = "Loading…"

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .gesture(MagnificationGesture().onChanged { value in print(value) })
            } else {
                Text(message)
            }
        }
        .navigationTitle(url.deletingPathExtension().lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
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
