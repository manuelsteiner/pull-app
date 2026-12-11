#if os(iOS)
import SwiftUI

/// One look for detail pages, after Pull Web's cards (`.card`, `.rows`):
/// a raised surface with a hairline border and 18 pt corners, its title
/// inside, and rows of a muted label and a value, divided by hairlines.
struct PullCardStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            configuration.label
                .font(.headline)
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            configuration.content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Palette.cardBorder, lineWidth: 1)
        }
    }
}

/// A label on the left in the muted colour, the value on the right.
struct PullRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            configuration.label
                .foregroundStyle(Palette.muted)
                .layoutPriority(1)
            Spacer(minLength: 8)
            configuration.content
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// Rows with a hairline between each pair; empty rows leave no gap.
struct PullRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { PullHairline() }
                    row
                }
            }
        }
        .labeledContentStyle(PullRowStyle())
    }
}

/// A card of rows: `PullSection("Recipe") { LabeledContent(…) }`.
struct PullSection<Content: View>: View {
    let title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        GroupBox {
            PullRows { content }
        } label: {
            if let title { Text(title) }
        }
        .groupBoxStyle(PullCardStyle())
    }
}

/// A card of tappable rows (beans, shots), hairlines inset past the artwork.
struct PullListCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { PullHairline().padding(.leading, 78) }
                    row
                }
            }
        }
        .background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.cardBorder, lineWidth: 1)
        }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
    }
}

/// A row in a list card: highlighted while pressed, or while selected in
/// the iPad's side-by-side columns.
struct PullRowButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
            .background(Palette.text.opacity(configuration.isPressed ? 0.08 : selected ? 0.09 : 0))
            .hoverEffect(.highlight)
    }
}

struct PullHairline: View {
    var body: some View {
        Rectangle().fill(Palette.divider).frame(height: 1).accessibilityHidden(true)
    }
}

/// Pull Web's rest dot: amber resting, green in its window, grey past its
/// best, an empty ring while frozen.
struct PullRestDot: View {
    let rest: WebBean.Rest

    var body: some View {
        Circle()
            .fill(fill)
            .overlay { if rest == .frozen { Circle().strokeBorder(Palette.dim, lineWidth: 1.5) } }
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var fill: Color {
        switch rest {
        case .resting: Palette.amber
        case .window: Palette.dotGreen
        case .past: Palette.dim
        case .frozen: Palette.dotInactive
        }
    }
}

/// Grams with one decimal, the way doses and yields read: 36 → "36.0".
func wholeGrams(_ grams: Int) -> String { tenths(grams * 10) }

/// "shop.example.com/beans/x" for "https://shop.example.com/beans/x/", as Pull Web shows links.
func displayURL(_ url: URL) -> String {
    var text = url.absoluteString
    for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
    if text.hasPrefix("www.") { text.removeFirst(4) }
    while text.hasSuffix("/") { text.removeLast() }
    return text
}

extension View {
    /// A page of cards on the app background, as wide as reads well.
    func pullDetailPage(maxWidth: CGFloat = 720) -> some View {
        self
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}
#endif
