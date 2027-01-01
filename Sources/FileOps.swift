import SwiftUI

/// loads, saves and other file changes, one at a time behind a blocking modal
@Observable @MainActor
final class FileOps {
    /// title of the op running, nil when idle
    private(set) var busy: String?
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var queued = 0

    func run<T: Sendable>(_ title: String, _ op: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        queued += 1
        let task = Task { @MainActor in
            await previous?.value
            busy = title
            defer {
                queued -= 1
                if queued == 0 { busy = nil }
            }
            return try await op()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }
}

/// covers the whole app while a file op runs; shows itself only once the op takes a moment
struct FileOpsModal: View {
    let title: String?

    var body: some View {
        ZStack {
            if let title {
                Color.black.opacity(0.25)
                ProgressView(title)
                    .padding(24)
                    .background(Chrome.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Chrome.line) }
            }
        }
        .ignoresSafeArea()
        .opacity(title == nil ? 0 : 1)
        .animation(title == nil ? nil : .easeIn(duration: 0.15).delay(0.3), value: title == nil)
        .allowsHitTesting(title != nil)
        .accessibilityAddTraits(title == nil ? [] : .isModal)
    }
}
