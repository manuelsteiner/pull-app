#if os(iOS)
import SwiftUI

/// A form row as in Settings and Contacts: the label stays on the left, the
/// value sits on the right with its unit, and the placeholder only says what
/// an empty value means ("Optional", "Default"). The HIG: placeholder text
/// disappears as people type, so a field keeps a separate label.
struct PullFieldRow: View {
    let title: String
    @Binding var text: String
    var prompt: String = ""
    var unit: String? = nil
    var identifier: String? = nil

    var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                TextField(title, text: $text, prompt: Text(prompt))
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(unit.map { "\(title) (\($0))" } ?? title)
                    .accessibilityIdentifier(identifier ?? "")
                if let unit {
                    Text(unit).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
            }
            .monospacedDigit()
        } label: {
            Text(title)
        }
    }
}

/// An optional day ("2026-11-16", empty when unset) as a date picker row.
/// Unset, the row says what that means ("Unknown", "Still frozen") and a tap
/// sets it to today; set, a clear button takes it away again.
struct PullOptionalDayRow: View {
    let title: String
    @Binding var day: String
    /// What an unset day means.
    let unset: String
    var latest: Date = .now

    var body: some View {
        if let date = WebBean.day(day) {
            HStack(spacing: 8) {
                DatePicker(title, selection: Binding(get: { date }, set: { day = Self.iso($0) }),
                           in: ...max(latest, date), displayedComponents: .date)
                Button("Clear \(title.lowercased())", systemImage: "xmark.circle.fill") { day = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Palette.dim)
            }
        } else {
            LabeledContent(title) {
                Button(unset) { day = Self.iso(min(.now, latest)) }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Sets it to today")
            }
        }
    }

    static func iso(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
#endif
