import Foundation

struct ShotDay<Value>: Identifiable {
    let id: Date
    let shots: [Value]

    static func group(_ shots: [Value], calendar: Calendar, date: (Value) -> Date) -> [Self] {
        let days = Dictionary(grouping: shots) { calendar.startOfDay(for: date($0)) }
        return days.keys.sorted(by: >).map { Self(id: $0, shots: days[$0, default: []]) }
    }

    func title(calendar: Calendar, now: Date) -> String {
        let today = calendar.startOfDay(for: now)
        if id == today { return String(localized: "Today") }
        if id == calendar.date(byAdding: .day, value: -1, to: today) { return String(localized: "Yesterday") }
        // Within the last week the weekday ("Tuesday"); then "9 Dec", with
        // the year only when it isn't this one, as Messages and Mail do.
        if let week = calendar.date(byAdding: .day, value: -6, to: today), id >= week {
            return id.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide))
        }
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated)
        if calendar.component(.year, from: id) != calendar.component(.year, from: today) { style = style.year() }
        return id.formatted(style)
    }
}
