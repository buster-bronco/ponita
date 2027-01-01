import SwiftUI

extension View {
    /// a short message at the bottom that goes away by itself or on a tap
    func toast(_ text: Binding<String?>, systemImage: String, font: Font = .footnote) -> some View {
        overlay(alignment: .bottom) {
            if let message = text.wrappedValue {
                Label(message, systemImage: systemImage)
                    .font(font)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background {
                        Capsule().fill(Chrome.fill).shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    }
                    .overlay { Capsule().strokeBorder(Chrome.line) }
                    .padding(.bottom, 6)
                    .transition(.opacity)
                    .onTapGesture { text.wrappedValue = nil }
            }
        }
        .animation(.default, value: text.wrappedValue)
        .task(id: text.wrappedValue) {
            guard let message = text.wrappedValue else { return }
            AccessibilityNotification.Announcement(message).post()
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            text.wrappedValue = nil
        }
    }
}
