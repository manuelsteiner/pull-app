import Foundation

// Compare for filter brews (Brews tab, iPhone and iPad): the numbers and the
// setup of two brews side by side, and which brew a comparison opens on.
// Foundation only, so `scripts/check-brew-compare.swift` can test it.

/// One brew as the comparison reads it: the record and, when it has one,
/// its curve's bloom, pours, drawdown and rates (nil without a curve).
struct BrewCompareSide: Equatable, Sendable {
    var durationDs: Int?
    var waterDg: Int?
    var doseDg: Int?
    var yieldDg: Int?
    var grind: String?
    var grinderID: String?
    var waterTempC: Double?
    var bloomWaterDg: Int?
    var bloomSeconds: Int?
    var pours: Int?
    var drawdownDs: Int?
    var pourRate: Double?
    var peakRate: Double?
    /// Setup in words.
    var method: String?
    var brewer: String?
    var recipe: String?
    var prep: [String] = []
    var grinder: String?
    var kettle: String?
    var bean: String?
}

/// A row of the numbers: this brew, the other, and the change from this
/// one to the other ("" when one side is missing).
struct CompareRow: Identifiable, Equatable, Sendable {
    let label: String
    let this: String
    let other: String
    let change: String
    var id: String { label }
}

/// A setup item in words: one value per line (prep steps), empty when none.
struct CompareSetup: Identifiable, Equatable, Sendable {
    let label: String
    let this: [String]
    let other: [String]
    var id: String { label }
}

enum BrewCompare {
    /// A time in whole seconds, rounded (3:15.5 is 3:16).
    static func wholeSeconds(_ ds: Int) -> Int { Int((Double(ds) / 10).rounded()) }

    /// "3:16" from whole seconds.
    static func clock(_ seconds: Int) -> String { brewClock(seconds * 10) }

    /// The numbers, in Pull Web's order; a row empty on both sides is left out.
    /// Times are rounded to whole seconds before the difference is taken.
    static func rows(_ a: BrewCompareSide, _ b: BrewCompareSide) -> [CompareRow] {
        var rows: [CompareRow] = []
        func add(_ label: String, _ x: Double?, _ y: Double?, show: (Double) -> String,
                 change: (Double, Double) -> String) {
            guard x != nil || y != nil else { return }
            rows.append(CompareRow(label: label, this: x.map(show) ?? "–", other: y.map(show) ?? "–",
                                   change: x.flatMap { x in y.map { change(x, $0) } } ?? ""))
        }
        func time(_ label: String, _ x: Int?, _ y: Int?) {
            add(label, x.map { Double(wholeSeconds($0)) }, y.map { Double(wholeSeconds($0)) },
                show: { clock(Int($0)) }, change: { difference($0, $1, unit: "s", digits: 0...0) })
        }
        // Numbers as shown (rounded to their digits) before the difference,
        // so 5.57 and 5.63 g/s, both 5.6, are the same.
        func shown(_ value: Double?, _ digits: ClosedRange<Int>) -> Double? {
            value.map { ($0 * pow(10, Double(digits.upperBound))).rounded() / pow(10, Double(digits.upperBound)) }
        }
        func number(_ label: String, _ x: Double?, _ y: Double?, unit: String, digits: ClosedRange<Int>) {
            add(label, shown(x, digits), shown(y, digits), show: { "\(format($0, digits)) \(unit)" },
                change: { difference($0, $1, unit: unit, digits: digits) })
        }
        func grams(_ dg: Int?) -> Double? { dg.map { Double($0) / 10 } }

        time("Time", a.durationDs, b.durationDs)
        number("Water", grams(a.waterDg), grams(b.waterDg), unit: "g", digits: 0...1)
        number("Dose", grams(a.doseDg), grams(b.doseDg), unit: "g", digits: 1...1)
        add("Ratio", shown(ratio(a), 1...1), shown(ratio(b), 1...1), show: brewRatioText,
            change: { difference($0, $1, unit: "", digits: 1...1) })
        number("In the cup", grams(a.yieldDg), grams(b.yieldDg), unit: "g", digits: 1...1)
        if nonEmpty(a.grind) != nil || nonEmpty(b.grind) != nil {
            let x = a.grind.flatMap(grindNumber), y = b.grind.flatMap(grindNumber)
            let sameGrinder = a.grinderID == b.grinderID
            let change = sameGrinder ? x.flatMap { x in y.map { difference(x, $0, unit: "", digits: 0...1) } } ?? "" : ""
            rows.append(CompareRow(label: "Grind", this: nonEmpty(a.grind) ?? "–", other: nonEmpty(b.grind) ?? "–",
                                   change: change))
        }
        number("Water temp", a.waterTempC, b.waterTempC, unit: "°C", digits: 0...1)
        number("Bloom", grams(a.bloomWaterDg), grams(b.bloomWaterDg), unit: "g", digits: 0...1)
        time("Bloom time", a.bloomSeconds.map { $0 * 10 }, b.bloomSeconds.map { $0 * 10 })
        add("Pours", a.pours.map(Double.init), b.pours.map(Double.init), show: { format($0, 0...0) },
            change: { difference($0, $1, unit: "", digits: 0...0) })
        time("Drawdown", a.drawdownDs, b.drawdownDs)
        number("Mean pour rate", a.pourRate, b.pourRate, unit: "g/s", digits: 1...1)
        number("Peak pour rate", a.peakRate, b.peakRate, unit: "g/s", digits: 1...1)
        return rows
    }

    /// Method with the brewer beside it, recipe, prep, grinder, kettle, bean;
    /// an item empty on both sides is left out.
    static func setup(_ a: BrewCompareSide, _ b: BrewCompareSide) -> [CompareSetup] {
        func method(_ side: BrewCompareSide) -> [String] {
            let line = [side.method, side.brewer].compactMap(nonEmpty).joined(separator: " · ")
            return line.isEmpty ? [] : [line]
        }
        func one(_ value: String?) -> [String] { [value].compactMap(nonEmpty) }
        return [
            CompareSetup(label: "Method", this: method(a), other: method(b)),
            CompareSetup(label: "Recipe", this: one(a.recipe), other: one(b.recipe)),
            CompareSetup(label: "Prep", this: a.prep.compactMap(nonEmpty), other: b.prep.compactMap(nonEmpty)),
            CompareSetup(label: "Grinder", this: one(a.grinder), other: one(b.grinder)),
            CompareSetup(label: "Kettle", this: one(a.kettle), other: one(b.kettle)),
            CompareSetup(label: "Bean", this: one(a.bean), other: one(b.bean))
        ]
        .filter { !$0.this.isEmpty || !$0.other.isEmpty }
    }

    /// The compared pour rate without the lifts (Pull Web's rule): the
    /// series split into runs by direction (rising above 0.5 g/s, falling
    /// below −0.5, still between), a run dropped whole when any value in it
    /// is above the brew's own peak pour rate or below −1 g/s. The chart
    /// breaks the line where kept points are more than 1 s apart. Without a
    /// peak pour rate, everything stays. The water poured keeps its lifts.
    static func withoutLifts(_ points: [(seconds: Double, rate: Double)], peak: Double?) -> [(seconds: Double, rate: Double)] {
        guard let peak else { return points }
        func direction(_ rate: Double) -> Int { rate > 0.5 ? 1 : rate < -0.5 ? -1 : 0 }
        var kept: [(seconds: Double, rate: Double)] = []
        var run: [(seconds: Double, rate: Double)] = []
        func close() {
            if !run.contains(where: { $0.rate > peak || $0.rate < -1 }) { kept += run }
            run = []
        }
        for point in points {
            if let last = run.last, direction(last.rate) != direction(point.rate) { close() }
            run.append(point)
        }
        close()
        return kept
    }

    /// The rate at a time for the readout: none inside a gap (kept points
    /// either side more than 1 s apart), nor more than 0.5 s outside the line.
    static func rate(_ points: [(seconds: Double, rate: Double)], at time: Double) -> Double? {
        guard let first = points.first, let last = points.last,
              time >= first.seconds - 0.5, time <= last.seconds + 0.5 else { return nil }
        if let after = points.firstIndex(where: { $0.seconds >= time }), after > 0,
           points[after].seconds - points[after - 1].seconds > 1.000_001 { return nil }
        return points.min { abs($0.seconds - time) < abs($1.seconds - time) }?.rate
    }

    /// Water over dose.
    static func ratio(_ side: BrewCompareSide) -> Double? { brewRatio(waterDg: side.waterDg, doseDg: side.doseDg) }

    /// From this brew to the other (other − this): "+12 s", "−0.5 g", "same"
    /// when equal as shown (the values come rounded to what's shown).
    static func difference(_ this: Double, _ other: Double, unit: String, digits: ClosedRange<Int>) -> String {
        let change = other - this
        guard abs(change) >= 0.5 * pow(10, Double(-digits.upperBound)) else { return "same" }
        let value = format(abs(change), digits)
        return "\(change > 0 ? "+" : "−")\(value)\(unit.isEmpty ? "" : " \(unit)")"
    }

    private static func format(_ value: Double, _ digits: ClosedRange<Int>) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }

    private static func grindNumber(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private static func nonEmpty(_ text: String?) -> String? {
        text.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    // MARK: Which brew it opens on

    /// A brew in a list, as the choice needs it.
    struct Candidate: Equatable, Sendable {
        let id: String
        let isBrew: Bool
        let beanID: String?
        /// `started_at`, else `created_at` (seconds).
        let at: Double
    }

    /// Pull Web's `before` cursor for this brew: `<when>:<id>`. Nil when the
    /// time isn't a whole number of seconds.
    static func cursor(at: Double, id: String) -> String? {
        Int64(exactly: at).map { "\($0):\(id)" }
    }

    /// The brew a comparison opens on: the filter brew before this one of the
    /// same bean, else the filter brew before it of any bean (the lists from
    /// `GET /brews?mode=brew&before=`, `sameBean` nil for a brew without a
    /// bean); nil opens the picker. Never this brew, a shot or a deleted one,
    /// nor one that isn't before it.
    static func previous(of original: Candidate, sameBean: [Candidate]?, any: [Candidate],
                         deleted: Set<String> = []) -> Candidate? {
        func earlier(_ list: [Candidate]) -> Candidate? {
            list.filter { brew in
                brew.isBrew && brew.id != original.id && !deleted.contains(brew.id)
                    && (brew.at < original.at || (brew.at == original.at && brew.id < original.id))
            }
            .max { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
        }
        if let beanID = original.beanID,
           let same = earlier((sameBean ?? []).filter { $0.beanID == beanID }) { return same }
        return earlier(any)
    }
}
