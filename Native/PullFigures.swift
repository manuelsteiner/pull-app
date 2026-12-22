#if os(iOS)
import SwiftUI

/// The big numbers at the top of the bean, shot and filter brew pages
/// (design/components.md "Figures"): always three equal columns set apart
/// by space, never rules, so the columns sit at the same x on every page
/// and a missing third value leaves its place empty. On iPad the row keeps
/// the phone's width instead of spreading out.
struct PullFigureRow: View {
    let columns: [AnyView]

    static let gap: CGFloat = 12
    static let maxWidth: CGFloat = 480

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            ForEach(0..<3, id: \.self) { index in
                Group {
                    if columns.indices.contains(index) { columns[index] } else { Color.clear.accessibilityHidden(true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One column: a small label, the value big with its unit (a lead such as
/// "1:" before it), and on shots and brews a dim line under it ("goal
/// 36 g"), reserved when empty so the rows line up. Beans have no line.
struct PullFigure<Value: View>: View {
    /// The line under the value: none at all (beans), or one reserved.
    enum Note {
        case none
        case line(String?)
    }

    let label: String
    var lead: String? = nil
    var unit: String? = nil
    var note: Note = .none
    @ViewBuilder let value: () -> Value

    /// 34 and 15 pt (17 for the lead) at the default size, growing with
    /// Dynamic Type so the numbers stay bigger than their labels.
    @ScaledMetric(relativeTo: .largeTitle) private var valueSize = 34
    @ScaledMetric(relativeTo: .subheadline) private var unitSize = 15
    @ScaledMetric(relativeTo: .body) private var leadSize = 17

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let lead { Text(lead).font(.system(size: leadSize)).foregroundStyle(Palette.muted) }
                value()
                    .font(.system(size: valueSize).monospacedDigit())
                    .tracking(-0.7)
                if let unit { Text(unit).font(.system(size: unitSize)).foregroundStyle(Palette.muted) }
            }
            // Shrinks instead of wrapping.
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            if case let .line(text) = note {
                Text(text ?? " ").font(.caption).foregroundStyle(Palette.dim).lineLimit(1)
            }
        }
    }
}
#endif
