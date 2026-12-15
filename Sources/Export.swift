import SwiftUI
import Photos
import UniformTypeIdentifiers

/// image formats a canvas exports to
enum ExportFormat {
    case png

    var type: UTType {
        switch self {
        case .png: .png
        }
    }

    /// `image` as a file of this format, its colour profile embedded
    func encoded(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ExportError.encoding
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.encoding }
        return data as Data
    }

    /// `image` written to a fresh temporary folder as `name` with this format's extension
    func file(_ image: CGImage, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name).appendingPathExtension(for: type)
        try encoded(image).write(to: url)
        return url
    }

    /// adds `image` to the photo library, asking for add-only access first
    func saveToPhotos(_ image: CGImage) async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw ExportError.photosDenied
        }
        let data = try encoded(image)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
}

enum ExportError: LocalizedError {
    case nothingToExport, encoding, photosDenied

    var errorDescription: String? {
        switch self {
        case .nothingToExport: "The canvas has no image to export."
        case .encoding: "The image couldn’t be encoded."
        case .photosDenied: "Ponita isn’t allowed to add to your photo library. Turn it on in Settings."
        }
    }
}

/// files handed to the share sheet
struct SharedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let files: SharedFiles

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files.urls, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
