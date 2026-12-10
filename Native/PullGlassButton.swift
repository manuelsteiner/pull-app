#if os(iOS) || os(watchOS)
import SwiftUI

/// Free-standing actions use Liquid Glass. Toolbar, form and dialog buttons
/// already get glass from the system, so this is only for buttons that sit
/// on the screen's own background.
extension View {
    /// Secondary action: clear glass, label in `tint`.
    func pullGlassButton(tint: Color = Palette.text) -> some View {
        buttonStyle(.glass).tint(tint)
    }

    /// Main action: glass filled with `Text`, label in `Background`.
    func pullProminentGlassButton() -> some View {
        buttonStyle(.glassProminent)
            .tint(Palette.text)
            .foregroundStyle(Palette.background)
            .font(.body.weight(.semibold))
            .controlSize(.large)
    }
}
#endif
