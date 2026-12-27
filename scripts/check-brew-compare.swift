import Foundation

// Compare for filter brews: the numbers (order, rounding, differences), the
// setup, and which brew a comparison opens on.
// swiftc -parse-as-library Native/ScaleProtocol.swift Native/BrewCore.swift Native/BrewCompare.swift scripts/check-brew-compare.swift -o /tmp/check-brew-compare
@main
struct CheckBrewCompare {
    static var passed = 0

    static func check(_ ok: Bool, _ what: String, file: StaticString = #file, line: UInt = #line) {
        precondition(ok, what, file: file, line: line)
        passed += 1
    }

    /// The device's decimal separator ("92,5" in German).
    static func n(_ value: Double, _ digits: ClosedRange<Int> = 1...1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }

    static func row(_ rows: [CompareRow], _ label: String) -> CompareRow? { rows.first { $0.label == label } }

    static func main() {
        numbers()
        setup()
        previous()
        lifts()
        print("check-brew-compare: \(passed) checks pass (numbers, rounding, differences, setup, previous brew, lifts)")
    }

    static func numbers() {
        let this = BrewCompareSide(durationDs: 1955, waterDg: 2500, doseDg: 150, yieldDg: 2150, grind: "22",
                                   grinderID: "g1", waterTempC: 93, bloomWaterDg: 450, bloomSeconds: 40, pours: 3,
                                   drawdownDs: 604, pourRate: 4.24, peakRate: 7.96)
        let other = BrewCompareSide(durationDs: 2074, waterDg: 2600, doseDg: 155, yieldDg: 2210, grind: "21,5",
                                    grinderID: "g1", waterTempC: 92.5, bloomWaterDg: 450, bloomSeconds: 45, pours: 4,
                                    drawdownDs: 596, pourRate: 4.5, peakRate: 7.96)
        let rows = BrewCompare.rows(this, other)
        check(rows.map(\.label) == ["Time", "Water", "Dose", "Ratio", "In the cup", "Grind", "Water temp", "Bloom",
                                    "Bloom time", "Pours", "Drawdown", "Mean pour rate", "Peak pour rate"],
              "rows in order: \(rows.map(\.label))")
        // 195.5 s rounds to 196 (3:16), 207.4 s to 207 (3:27): +11 s, not +12 or +11.9.
        check(row(rows, "Time") == CompareRow(label: "Time", this: "3:16", other: "3:27", change: "+11 s"),
              "time rounded to whole seconds before the difference: \(String(describing: row(rows, "Time")))")
        check(row(rows, "Water")?.this == "250 g" && row(rows, "Water")?.change == "+10 g", "water in whole grams")
        check(row(rows, "Dose")?.this == "\(n(15)) g" && row(rows, "Dose")?.change == "+\(n(0.5)) g", "dose")
        check(row(rows, "Ratio")?.this == "1:\(n(16.7))" && row(rows, "Ratio")?.other == "1:\(n(16.8))",
              "ratio water / dose: \(String(describing: row(rows, "Ratio")))")
        check(row(rows, "Ratio")?.change == "+\(n(0.1))", "ratio difference")
        check(row(rows, "In the cup")?.change == "+\(n(6))" + " g", "in the cup")
        check(row(rows, "Grind")?.other == "21,5" && row(rows, "Grind")?.change == "−\(n(0.5, 0...1))",
              "grind on the same grinder: \(String(describing: row(rows, "Grind")))")
        check(row(rows, "Water temp")?.this == "93 °C" && row(rows, "Water temp")?.change == "−\(n(0.5, 0...1)) °C",
              "water temp")
        check(row(rows, "Bloom")?.change == "same", "the same bloom water: same")
        check(row(rows, "Bloom time") == CompareRow(label: "Bloom time", this: "0:40", other: "0:45", change: "+5 s"),
              "bloom time m:ss")
        check(row(rows, "Pours") == CompareRow(label: "Pours", this: "3", other: "4", change: "+1"), "pours")
        // 60.4 s → 60 (1:00), 59.6 s → 60 (1:00): same once rounded.
        check(row(rows, "Drawdown") == CompareRow(label: "Drawdown", this: "1:00", other: "1:00", change: "same"),
              "drawdown rounded before the difference")
        check(row(rows, "Mean pour rate")?.this == "\(n(4.2)) g/s" && row(rows, "Mean pour rate")?.change == "+\(n(0.3)) g/s",
              "mean pour rate")
        check(row(rows, "Peak pour rate")?.change == "same", "peak pour rate same")

        // Another grinder: no grind difference.
        var elsewhere = other
        elsewhere.grinderID = "g2"
        check(row(BrewCompare.rows(this, elsewhere), "Grind")?.change == "", "another grinder: no difference")
        // One side missing: a dash and no difference; both missing: no row.
        let typed = BrewCompareSide(durationDs: 1800, waterDg: 2500, doseDg: 150)
        let typedRows = BrewCompare.rows(this, typed)
        check(row(typedRows, "Bloom") == CompareRow(label: "Bloom", this: "45 g", other: "–", change: ""),
              "a typed-in brew without a curve: a dash, no difference")
        check(row(typedRows, "Time")?.change == "−16 s", "a shorter brew: minus")
        let plain = BrewCompare.rows(typed, typed)
        check(plain.map(\.label) == ["Time", "Water", "Dose", "Ratio"], "rows empty on both sides left out: \(plain.map(\.label))")
        check(plain.allSatisfy { $0.change == "same" }, "the same brew: same throughout")
        check(BrewCompare.rows(BrewCompareSide(), BrewCompareSide()).isEmpty, "nothing known: no rows")
        // No ratio without a dose.
        check(row(BrewCompare.rows(BrewCompareSide(waterDg: 2500), BrewCompareSide(waterDg: 2500)), "Ratio") == nil,
              "no ratio without a dose")
        // Rounded as shown before the difference: 5.57 and 5.63 are both 5.6.
        let close = BrewCompare.rows(BrewCompareSide(pourRate: 4.24, peakRate: 5.57),
                                     BrewCompareSide(pourRate: 4.26, peakRate: 5.63))
        check(row(close, "Peak pour rate") == CompareRow(label: "Peak pour rate", this: "\(n(5.6)) g/s",
                                                         other: "\(n(5.6)) g/s", change: "same"),
              "equal as shown: same, not +0.1: \(String(describing: row(close, "Peak pour rate")))")
        check(row(close, "Mean pour rate")?.change == "+\(n(0.1)) g/s", "4.24 → 4.2, 4.26 → 4.3: +0.1")
        // 16.66 and 16.74 are both 16.7.
        let ratios = BrewCompare.rows(BrewCompareSide(waterDg: 2499, doseDg: 150), BrewCompareSide(waterDg: 2511, doseDg: 150))
        check(row(ratios, "Ratio")?.change == "same", "ratios equal as shown: same")
        // 4:59.5 → 5:00.
        check(row(BrewCompare.rows(BrewCompareSide(durationDs: 2995), BrewCompareSide(durationDs: 3004)), "Time")
                == CompareRow(label: "Time", this: "5:00", other: "5:00", change: "same"), "4:59.5 rounds to 5:00")
    }

    static func setup() {
        var a = BrewCompareSide()
        a.method = "Pour over"; a.brewer = "V60 02"; a.recipe = "Bag test 93"; a.prep = ["Paper rinse", "WDT 3"]
        a.grinder = "Comandante"; a.kettle = "Stagg EKG Pro"; a.bean = "Kigeyo"
        var b = a
        b.brewer = "Chemex"; b.prep = ["Paper rinse"]; b.kettle = nil
        let items = BrewCompare.setup(a, b)
        check(items.map(\.label) == ["Method", "Recipe", "Prep", "Grinder", "Kettle", "Bean"], "setup order")
        check(items[0].this == ["Pour over · V60 02"] && items[0].other == ["Pour over · Chemex"], "method with the brewer")
        check(items[1].this == items[1].other, "the same recipe: same")
        check(items[2].this == ["Paper rinse", "WDT 3"] && items[2].other == ["Paper rinse"], "prep step by step")
        check(items[4].other.isEmpty && items[4].this == ["Stagg EKG Pro"], "no kettle on one side: empty")
        check(BrewCompare.setup(BrewCompareSide(), BrewCompareSide()).isEmpty, "nothing on either side: no items")
        var methodOnly = BrewCompareSide()
        methodOnly.method = "AeroPress"
        check(BrewCompare.setup(methodOnly, BrewCompareSide()).first?.this == ["AeroPress"], "a method without a brewer")
    }

    static func lifts() {
        // 0.2 s apart: a pour at 4–5 g/s, a lift (−109, then +109), still, a pour.
        var points: [(seconds: Double, rate: Double)] = []
        func add(_ from: Double, _ rates: [Double]) { for (i, r) in rates.enumerated() { points.append((from + Double(i) * 0.2, r)) } }
        add(0, [0, 4.8, 5.2, 5.0, 4.9])          // rising run, peak 5.2
        add(1.0, [0.1, 0, 0])                   // still
        add(1.6, [-109, -80, -50])              // falling: the lift
        add(2.2, [109, 80, 60])                 // rising: back down, above the peak
        add(2.8, [0, 0.2, 0])                   // still
        add(3.4, [4.0, 5.1, 3.2])               // rising, within the peak
        add(4.0, [-0.8, 0])                     // a small dip: falling run at −0.8
        let kept = BrewCompare.withoutLifts(points, peak: 5.2)
        check(kept.count == points.count - 6, "the lift's two runs dropped: \(kept.count) of \(points.count)")
        check(!kept.contains { $0.rate > 5.2 || $0.rate < -1 }, "nothing above the peak or below −1 kept")
        check(kept.contains { abs($0.rate + 0.8) < 0.001 }, "a dip to −0.8 stays")
        check(BrewCompare.withoutLifts(points, peak: nil).count == points.count, "no peak pour rate: everything stays")
        // A falling run reaching −1.5: dropped (no stub below zero).
        let stub = BrewCompare.withoutLifts([(0, 3), (0.2, -0.6), (0.4, -1.5), (0.6, -0.7), (0.8, 0)], peak: 5)
        check(stub.map(\.rate) == [3, 0], "a falling run reaching −1.5 dropped whole: \(stub.map(\.rate))")
        // The rise back above the peak takes its whole run with it.
        let rise = BrewCompare.withoutLifts([(0, 0), (0.2, 2), (0.4, 9), (0.6, 3), (0.8, 0)], peak: 5)
        check(rise.map(\.rate) == [0, 0], "a rising run with a value above the peak dropped whole")
        // The readout: nothing inside the gap (1.4 → 2.8 s), values either side.
        check(BrewCompare.rate(kept, at: 2.0) == nil, "no rate inside the gap")
        check(BrewCompare.rate(kept, at: 1.4) == 0, "the rate just before the gap")
        check(BrewCompare.rate(kept, at: 3.6) == 5.1, "the rate after it")
        check(BrewCompare.rate(kept, at: 10) == nil, "nothing past the line")
        check(BrewCompare.rate([], at: 1) == nil, "no line, no rate")
    }

    static func previous() {
        typealias C = BrewCompare.Candidate
        let original = C(id: "b5", isBrew: true, beanID: "A", at: 1000)
        let sameEarlier = C(id: "b4", isBrew: true, beanID: "A", at: 900)
        let otherEarlier = C(id: "x4", isBrew: true, beanID: "B", at: 950)
        check(BrewCompare.cursor(at: 1000, id: "b5") == "1000:b5", "cursor <when>:<id>")
        check(BrewCompare.cursor(at: 1000.5, id: "b5") == nil, "cursor only for whole seconds")
        check(BrewCompare.previous(of: original, sameBean: [sameEarlier], any: [otherEarlier]) == sameEarlier,
              "the same bean's earlier brew first, even when another bean's is newer")
        check(BrewCompare.previous(of: original, sameBean: [], any: [otherEarlier, sameEarlier]) == otherEarlier,
              "none of the same bean: the newest earlier brew of any bean")
        check(BrewCompare.previous(of: original, sameBean: [], any: []) == nil, "none at all: the picker")
        // Never this brew, a shot, a deleted one or a later one.
        let shot = C(id: "s4", isBrew: false, beanID: "A", at: 990)
        let later = C(id: "b6", isBrew: true, beanID: "A", at: 1100)
        let deleted = C(id: "b3", isBrew: true, beanID: "A", at: 980)
        check(BrewCompare.previous(of: original, sameBean: [original, shot, later, deleted, sameEarlier], any: [],
                                   deleted: ["b3"]) == sameEarlier,
              "skips itself, shots, later and deleted brews")
        check(BrewCompare.previous(of: original, sameBean: [shot], any: [shot]) == nil, "a shot never: the picker")
        // A list of the same bean that carries another bean's brew: not taken as the same bean.
        check(BrewCompare.previous(of: original, sameBean: [otherEarlier], any: [otherEarlier]) == otherEarlier,
              "another bean in the bean list counts only as any bean")
        // No bean: any bean's earlier brew.
        let beanless = C(id: "n1", isBrew: true, beanID: nil, at: 1000)
        check(BrewCompare.previous(of: beanless, sameBean: nil, any: [sameEarlier]) == sameEarlier, "a brew without a bean")
        // The same second: the id breaks the tie as the cursor does.
        let tie = C(id: "b1", isBrew: true, beanID: "A", at: 1000)
        check(BrewCompare.previous(of: original, sameBean: [tie, sameEarlier], any: []) == tie, "same second, lower id: earlier")
        let tieAfter = C(id: "b9", isBrew: true, beanID: "A", at: 1000)
        check(BrewCompare.previous(of: original, sameBean: [tieAfter], any: []) == nil, "same second, higher id: later")
    }
}
