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
        return id.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                                             calendar: calendar, timeZone: calendar.timeZone))
    }
}
