import SwiftUI
import UIKit

/// the foreground and background swatches: one opens the picker, the other swaps them
struct ColorPill: View {
    @Binding var colors: PaintColors
    @Binding var showingPicker: Bool

    var body: some View {
        HStack(spacing: -6) {
            Button { showingPicker.toggle() } label: {
                swatch(colors.foreground, size: 24)
                    .padding(.leading, 16)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Foreground Color")
            .zIndex(1)
            .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
                SystemColorPicker(color: $colors.foreground)
                    .frame(width: 375, height: 560)
                    .presentationCompactAdaptation(.popover)
            }
            Button {
                colors = PaintColors(foreground: colors.background, background: colors.foreground)
            } label: {
                swatch(colors.background, size: 18)
                    .padding(.trailing, 16)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Swap Colors")
        }
        .buttonStyle(.plain)
        .background(.regularMaterial, in: Capsule())
    }

    private func swatch(_ color: PaintColors.RGB, size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color(cgColor: color.cgColor))
            .strokeBorder(Color.primary.opacity(0.35))
            .frame(width: size, height: size)
    }
}

private struct SystemColorPicker: UIViewControllerRepresentable {
    @Binding var color: PaintColors.RGB

    func makeCoordinator() -> Coordinator { Coordinator(color: $color) }

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = UIColor(cgColor: color.cgColor)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIColorPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        let color: Binding<PaintColors.RGB>

        init(color: Binding<PaintColors.RGB>) {
            self.color = color
        }

        func colorPickerViewController(_ picker: UIColorPickerViewController, didSelect color: UIColor,
                                       continuously: Bool) {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            guard color.getRed(&red, green: &green, blue: &blue, alpha: nil) else { return }
            self.color.wrappedValue = PaintColors.RGB(red: red, green: green, blue: blue)
        }
    }
}
