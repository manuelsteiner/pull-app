import SwiftUI

struct PullReadyBeanTitle: View {
    let name: String
    let origin: String?
    let nameFont: Font
    let descriptionFont: Font
    let muted: Color

    var body: some View {
        let description = origin.flatMap { value in
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
        }
        VStack(spacing: 2) {
            Text(name)
                .font(nameFont)
                .lineLimit(1, reservesSpace: true)
                .minimumScaleFactor(0.7)
            Text(description ?? " ")
                .font(descriptionFont)
                .foregroundStyle(muted)
                .lineLimit(1, reservesSpace: true)
                .minimumScaleFactor(0.8)
                .accessibilityHidden(description == nil)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// The ready screens' status, the same in Pull and Brew on every device:
/// a row of issue icons, then one line of text (Pull's issue label, Brew's
/// problem). The text keeps its line when it fades, so nothing below moves.
struct PullReadyStatus<Icons: View>: View {
    let text: String
    let showsText: Bool
    let iconSize: CGFloat
    /// The text's fade.
    var fade: Animation? = nil
    @ViewBuilder let icons: () -> Icons

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) { icons() }
                .frame(height: iconSize)
            Text(text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .opacity(showsText ? 1 : 0)
                .animation(fade, value: showsText)
                .accessibilityHidden(!showsText)
        }
        .font(.caption2)
        .frame(maxWidth: .infinity)
    }
}

#if os(iOS)
/// The ready screens' rows on the iPhone and iPad, shared by Pull and Brew
/// so the Pull | Brew switch swaps only what has to change: every row has
/// a fixed height, so the card sits at the same y in both.
enum PhoneReadyLayout {
    static let statusHeight: CGFloat = 32
    static let iconSize: CGFloat = 15
    /// Each line under the grams; both are reserved.
    static let lineHeight: CGFloat = 14
    /// Under the dots: Brew's chips, Pull's "Ready".
    static let extrasTop: CGFloat = 10
    static let extrasHeight: CGFloat = 30
    /// The hold pill and the line under it.
    static let pillHeight: CGFloat = 52
    static let contextTop: CGFloat = 4
    static let contextHeight: CGFloat = 18
}

/// The card: the bean's name and origin, the big number (the target in
/// Pull, the dose in Brew), and two lines under it.
struct PhoneReadyCard<Grams: View, Line: View, Detail: View>: View {
    let name: String
    let origin: String?
    @ViewBuilder let grams: () -> Grams
    @ViewBuilder let line: () -> Line
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        VStack(spacing: 3) {
            PullReadyBeanTitle(name: name, origin: origin, nameFont: .headline.weight(.medium),
                               descriptionFont: .subheadline, muted: Palette.muted)
            grams().frame(maxWidth: 240)
            row(line)
            row(detail)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
    }

    private func row(_ content: () -> some View) -> some View {
        ZStack {
            Color.clear
            content()
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(Palette.muted)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: PhoneReadyLayout.lineHeight)
    }
}
#endif
