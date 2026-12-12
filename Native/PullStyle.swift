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

/// A rating as whole drops, read-only: "●●●●○" in crema (the shot page's).
struct PullRatingDrops: View {
    let rating: Int

    var body: some View {
        Text(String(repeating: "●", count: rating) + String(repeating: "○", count: max(0, 5 - rating)))
            .font(.footnote).tracking(2).foregroundStyle(Palette.crema)
            .accessibilityLabel("Rating \(rating) of 5")
    }
}

/// The flavour profile as small outlined capsules that wrap (Pull Web's
/// `.flavours`): hairline border, muted text. With `remove`, each chip has
/// an × that takes it away (the editor's token field).
struct PullFlavourChips: View {
    let notes: [String]
    var remove: ((String) -> Void)? = nil

    var body: some View {
        if let remove {
            PullWrap(spacing: 6) {
                ForEach(notes, id: \.self) { note in
                    Button { remove(note) } label: {
                        chip(note, removable: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(note)
                    .accessibilityHint("Removes this note")
                }
            }
        } else {
            PullWrap(spacing: 6) {
                ForEach(notes, id: \.self) { chip($0, removable: false) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Flavour profile: " + notes.joined(separator: ", "))
        }
    }

    private func chip(_ note: String, removable: Bool) -> some View {
        HStack(spacing: 4) {
            Text(note).lineLimit(1)
            if removable { Image(systemName: "xmark").font(.caption2.weight(.semibold)) }
        }
        .font(.caption)
        .foregroundStyle(Palette.muted)
        .padding(.horizontal, 10).padding(.vertical, 3)
        .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 1) }
        .contentShape(Capsule())
    }
}

/// "New bag" over a bag's art (Pull Web's `.new-pill`): a capsule on the
/// card surface with a hairline border and a soft shadow, in the small caps
/// tag style. Compact, over small list art, it reads "New" a size smaller
/// and hangs centred over the art's bottom edge; wide, over large art, it
/// reads "New bag" 8 pt in from the top-left corner. Decorative: the row
/// says "New bag" itself.
struct PullNewBagPill: View {
    var wide = false

    var body: some View {
        let size: CGFloat = wide ? 12 : 10
        Text(wide ? "New bag" : "New")
            .font(.system(size: size, weight: .regular))
            .tracking(size * 0.08)
            .textCase(.uppercase)
            .foregroundStyle(Palette.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, wide ? 9 : 6)
            .padding(.vertical, wide ? 4 : 2)
            .background(Palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.cardBorder, lineWidth: 1) }
            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Lays the New bag pill over this art without changing its size, so
    /// the row around it doesn't move.
    @ViewBuilder func newBagPill(_ shown: Bool, wide: Bool = false) -> some View {
        if !shown {
            self
        } else if wide {
            overlay(alignment: .topLeading) { PullNewBagPill(wide: true).padding(8) }
        } else {
            overlay(alignment: .bottom) {
                PullNewBagPill().alignmentGuide(.bottom) { $0[.bottom] - 7 }
            }
        }
    }
}

/// Lays its views out in rows, wrapping onto the next when a row is full.
struct PullWrap: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .init(width: min(size.width, bounds.width), height: size.height))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.init(width: width, height: nil))
            let item = min(size.width, width)
            if let last = rows.last, last.width + spacing + item <= width {
                rows[rows.count - 1] = (last.indices + [index], last.width + spacing + item, max(last.height, size.height))
            } else {
                rows.append(([index], item, size.height))
            }
        }
        return rows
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

extension Palette {
    /// A selected row in the iPad's side-by-side columns.
    static var selectedCard: Color { Palette.text.opacity(0.09) }
}

extension View {
    /// Beans and shots: the system's inset list on the app background,
    /// rows on the card colour, so swipe actions and selection are native.
    func pullList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .listSectionSpacing(14)
    }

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
