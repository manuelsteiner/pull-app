import Foundation

/// The bean page's dial-in (`GET /api/v1/stats/beans/{id}` → `dial_in`):
/// grind against time, per setup. The server groups the brews into setups,
/// names them, orders them and picks the one to open on; the app shows what
/// it gets. A list is empty when there's nothing to compare.
struct WebDialIn: Decodable, Equatable {
    struct Point: Decodable, Equatable, Identifiable {
        let id: String
        /// Unix seconds.
        let at: TimeInterval
        let grind: Double
        /// As typed.
        let grindText: String
        let durationDs: Int
        let rating: Int?
        /// Filter brews with a curve.
        let drawdownDs: Int?

        var date: Date { Date(timeIntervalSince1970: at) }
        var seconds: Double { Double(durationDs) / 10 }
    }

    struct Setup: Decodable, Equatable {
        /// What tells it from the bag's other setups; all of it when it's the only one.
        let label: String
        /// What every setup here shares.
        let shared: String
        /// The one to open on.
        let selected: Bool
        /// Newest first.
        let points: [Point]
    }

    var espresso: [Setup] = []
    var filter: [Setup] = []

    var isEmpty: Bool { espresso.isEmpty && filter.isEmpty }

    init(espresso: [Setup] = [], filter: [Setup] = []) {
        self.espresso = espresso
        self.filter = filter
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        espresso = try container.decodeIfPresent([Setup].self, forKey: .espresso) ?? []
        filter = try container.decodeIfPresent([Setup].self, forKey: .filter) ?? []
    }

    private enum CodingKeys: String, CodingKey { case espresso, filter }

    /// The setup to show: the one picked by label while it's still there,
    /// else the server's choice, else the first.
    static func current(_ setups: [Setup], picked: String?) -> Setup? {
        setups.first { $0.label == picked } ?? setups.first(where: \.selected) ?? setups.first
    }
}

/// The stats reply, read only for its dial-in. A missing `dial_in` (an
/// older server) or one that doesn't decode is nil, never an error.
struct WebBeanStatsReply: Decodable {
    let dialIn: WebDialIn?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dialIn = try? container.decodeIfPresent(WebDialIn.self, forKey: .dialIn)
    }

    private enum CodingKeys: String, CodingKey { case dialIn }

    /// The reply as the app decodes it (snake case to camel case).
    static func decode(_ data: Data) throws -> WebBeanStatsReply {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(WebBeanStatsReply.self, from: data)
    }
}

/// The dial-in chart's axes, as Pull Web's `grind_chart` draws them: the
/// grind padded by a tenth of its spread (half a step at least) with about
/// four ticks on a 0.1 / 0.2 / 0.5 / 1 / 2 / 5 / 10 step; espresso time in
/// whole seconds, 2 s around the shots and 6 s wide at least, about three
/// lines; filter time 5 s around the brews and 45 s wide at least, lines
/// every quarter, half or whole minute (`filter_range`, `filter_step`).
struct DialInAxes: Equatable {
    let filter: Bool
    let grind: ClosedRange<Double>
    let grindStep: Double
    let grindTicks: [Double]
    let time: ClosedRange<Double>
    let timeStep: Double
    let timeTicks: [Double]

    init(_ points: [WebDialIn.Point], filter: Bool) {
        self.filter = filter
        let grinds = points.map(\.grind)
        let times = points.map(\.seconds)

        let low = grinds.min() ?? 0, high = grinds.max() ?? 0
        let pad = max((high - low) * 0.1, 0.5)
        grind = (low - pad)...(high + pad)
        let raw = (grind.upperBound - grind.lowerBound) / 4
        grindStep = [0.1, 0.2, 0.5, 1, 2, 5, 10].first { $0 >= raw - 1e-9 } ?? 10
        grindTicks = Self.ticks(grind, step: grindStep)

        if filter {
            time = Self.filterRange(times)
            timeStep = Self.filterStep(time)
        } else {
            var lo = max(((times.min() ?? 0) - 2).rounded(.down), 0)
            var hi = ((times.max() ?? 0) + 2).rounded(.up)
            if hi - lo < 6 { lo = max(lo - 2, 0); hi += 2 }
            time = lo...hi
            timeStep = max(((hi - lo) / 3).rounded(.up), 1)
        }
        timeTicks = Self.ticks(time, step: timeStep)
    }

    /// 5 s around the brews, at least 45 s wide, grown on both sides.
    static func filterRange(_ seconds: [Double]) -> ClosedRange<Double> {
        let lo = (seconds.min() ?? 0) - 5
        let hi = (seconds.max() ?? 0) + 5
        let grow = max(45 - (hi - lo), 0) / 2
        return max(lo - grow, 0)...(hi + grow)
    }

    /// Lines every quarter, half or whole minute: about three of them.
    static func filterStep(_ range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        return [15.0, 30, 60, 120, 300].first { span / $0 <= 4 } ?? 300
    }

    /// Every multiple of `step` inside the range, counted rather than summed
    /// so 0.1 steps don't drift past the last one.
    static func ticks(_ range: ClosedRange<Double>, step: Double) -> [Double] {
        let first = (range.lowerBound / step - 1e-9).rounded(.up)
        let last = (range.upperBound / step + 1e-9).rounded(.down)
        guard first <= last else { return [] }
        return stride(from: first, through: last, by: 1).map { ($0 * step * 1e6).rounded() / 1e6 }
    }

    func grindLabel(_ value: Double) -> String {
        String(format: grindStep < 1 ? "%.1f" : "%.0f", value)
    }

    func timeLabel(_ seconds: Double) -> String {
        filter ? DialInText.clock(Int((seconds * 10).rounded())) : String(format: "%.0f", seconds)
    }
}

enum DialInText {
    /// Pull Web's `clock`: "45 s" under a minute, else "3:08", to the second.
    static func clock(_ ds: Int) -> String {
        let s = (max(ds, 0) + 5) / 10
        return s < 60 ? "\(s) s" : "\(s / 60):\(String(format: "%02d", s % 60))"
    }

    static func tenths(_ ds: Int) -> String {
        let whole = ds >= 0 ? ds / 10 : -((-ds + 9) / 10)
        return "\(whole).\(((ds % 10) + 10) % 10)"
    }

    /// The time part of a dot's tip: "28.4 s", or "3:08, drawdown 0:41".
    static func time(_ point: WebDialIn.Point, filter: Bool) -> String {
        guard filter else { return "\(tenths(point.durationDs)) s" }
        return clock(point.durationDs) + (point.drawdownDs.map { ", drawdown \(clock($0))" } ?? "")
    }

    /// "Grind 12: 3:08, drawdown 0:41, Sunday".
    static func tip(_ point: WebDialIn.Point, filter: Bool, day: String) -> String {
        "Grind \(point.grindText): \(time(point, filter: filter)), \(day)"
    }

    /// "1 brew", "7 shots".
    static func count(_ n: Int, filter: Bool) -> String {
        "\(n) " + (filter ? (n == 1 ? "brew" : "brews") : (n == 1 ? "shot" : "shots"))
    }

    static func sub(filter: Bool) -> String {
        filter ? "total time by grind setting" : "seconds by grind setting"
    }

    /// "Grind against brew time, 4 brews".
    static func summary(_ n: Int, filter: Bool) -> String {
        "Grind against \(filter ? "brew" : "shot") time, \(count(n, filter: filter))"
    }

    /// What follows the caption's " · ": what the setups share, or the only
    /// setup's own label. Nil when there's nothing to add.
    static func context(_ setup: WebDialIn.Setup, only: Bool) -> String? {
        let text = only ? setup.label : setup.shared
        return text.isEmpty ? nil : text
    }
}
