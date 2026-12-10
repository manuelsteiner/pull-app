#if os(iOS)
import SwiftUI

struct PullSecondaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(isEnabled ? Palette.text : Palette.muted)
            .background(Palette.text.opacity(configuration.isPressed ? 0.14 : 0.06), in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.muted.opacity(0.55), lineWidth: 1) }
            .contentShape(Capsule())
    }
}

#endif
