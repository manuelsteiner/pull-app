#if os(iOS) || os(watchOS)
import SwiftUI

/// Free-standing actions use Liquid Glass from iOS 26 / watchOS 26 and keep their
/// earlier look before that. Toolbar, form and dialog buttons already get glass from
/// the system, so this is only for buttons that sit on the screen's own background.
extension View {
    /// Secondary action: clear glass, label in `tint`.
    @ViewBuilder
    func pullGlassButton<Fallback: ButtonStyle>(tint: Color = Palette.text, fallback: Fallback) -> some View {
        if #available(iOS 26, watchOS 26, *) {
            buttonStyle(.glass).tint(tint)
        } else {
            buttonStyle(fallback)
        }
    }

    @ViewBuilder
    func pullGlassButton<Fallback: PrimitiveButtonStyle>(tint: Color = Palette.text, fallback: Fallback) -> some View {
        if #available(iOS 26, watchOS 26, *) {
            buttonStyle(.glass).tint(tint)
        } else {
            buttonStyle(fallback)
        }
    }

    /// Main action: glass filled with `Text`, label in `Background`, as the filled capsule was.
    @ViewBuilder
    func pullProminentGlassButton<Fallback: ButtonStyle>(fallback: Fallback) -> some View {
        if #available(iOS 26, watchOS 26, *) {
            buttonStyle(.glassProminent)
                .tint(Palette.text)
                .foregroundStyle(Palette.background)
                .font(.body.weight(.semibold))
                .controlSize(.large)
        } else {
            buttonStyle(fallback)
        }
    }
}
#endif
