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

/// Where the bag is in its rest window: the state on one line ("● Resting,
/// ready in 3 days"), then a line from roasting past the window's end with
/// the window shaded and today marked, then "Day 4" and "Window 7–21 days".
struct PullRestTimeline: View {
    let rest: WebBean.Rest
    let age: Int
    let window: [Int]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PullRestDot(rest: rest)
                Text(rest.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            bar.frame(height: 12)
            HStack {
                Text(age == 1 ? "Day 1 off roast" : "Day \(age) off roast")
                Spacer(minLength: 8)
                Text("Window \(window[0])–\(window[1]) days")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rest")
        .accessibilityValue("\(rest.label). Day \(age) off roast, window \(window[0]) to \(window[1]) days.")
    }

    /// Days shown: past the window by half its length (at least 3 days), or
    /// to today, but never more than twice the window's end.
    private var span: Double {
        let tail = max(3, (window[1] - window[0]) / 2)
        return Double(max(window[1] + tail, min(age + 1, window[1] * 2), 1))
    }

    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let x = { (day: Double) in min(max(day / span, 0), 1) * width }
            let from = x(Double(window[0]))
            let to = x(Double(window[1]))
            let today = x(Double(age))
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track).frame(height: 4)
                Capsule().fill(Palette.dotGreen.opacity(isWindow ? 0.9 : 0.45))
                    .frame(width: max(to - from, 4), height: 4)
                    .offset(x: from)
                Circle()
                    .fill(rest == .frozen ? Palette.card : marker)
                    .overlay { Circle().strokeBorder(rest == .frozen ? Palette.dim : Palette.card, lineWidth: 2) }
                    .frame(width: 12, height: 12)
                    .offset(x: min(max(today - 6, 0), width - 12))
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var isWindow: Bool {
        if case .window = rest { return true }
        return false
    }

    private var marker: Color {
        switch rest {
        case .resting: Palette.amber
        case .window: Palette.dotGreen
        case .past, .frozen: Palette.dim
        }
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

/// "New bag" on a Beans list row (Pull Web's `.new-pill`): a capsule on the
/// card surface with a hairline border and a soft shadow, in the small caps
/// tag style. Compact, in a list row's top-right corner, it reads "New" a
/// size smaller; wide, over large art, "New bag". Decorative: the row says
/// "New bag" itself. With `fill`, it takes the width it is offered, the
/// word centred in it (a Beans row makes it as wide as the grams below).
struct PullNewBagPill: View {
    var wide = false
    var fill = false

    var body: some View {
        let size: CGFloat = wide ? 12 : 10
        Text(wide ? "New bag" : "New")
            .font(.system(size: size, weight: .regular))
            .tracking(size * 0.08)
            .textCase(.uppercase)
            .foregroundStyle(Palette.text)
            .lineLimit(1)
            .fixedSize()
            .frame(maxWidth: fill ? .infinity : nil)
            .padding(.horizontal, wide ? 9 : 7)
            .padding(.vertical, wide ? 4 : 2)
            .background(Palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.cardBorder, lineWidth: 1) }
            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The wide pill 8 pt in from large art's top-left corner, laid over
    /// it without changing its size.
    @ViewBuilder func newBagPillOnArt(_ shown: Bool) -> some View {
        if shown {
            overlay(alignment: .topLeading) { PullNewBagPill(wide: true).padding(8) }
        } else {
            self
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

/// A Form in Pull's colours: `Form { … }` with the app's paper behind it
/// and every row on the card colour (see `pullForm()`).
struct PullForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content.pullRows() }.pullForm()
    }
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

    /// Settings, editors and sheets: a grouped Form or List on the app's
    /// paper with its rows on the card colour (Pull Web's beige page and
    /// cream cards), never the system's grey grouped background.
    /// (`listRowBackground` set on the Form itself reaches no row, so the
    /// rows' colour comes from `pullRows()` on the content, or `PullForm`.)
    func pullForm() -> some View {
        scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
    }

    /// The card colour for every row and section inside a Form or List.
    func pullRows() -> some View {
        listRowBackground(Palette.card)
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
