import Foundation

// Brew mode's logic without UI: methods, recipe cues, what a filter curve
// says, and a running brew (pull-web `pull_domain::brew`, docs/api.md
// "Filter brews"). Foundation only, so the scripts in `scripts/` can test it.

/// A filter method, as pull-web names and labels it (`brew::Method`).
enum BrewMethod: String, CaseIterable, Codable, Sendable {
    case pourover, aeropress, immersion, hybrid, moka, siphon, turkish, coldbrew, other

    var label: String {
        switch self {
        case .pourover: "Pour over"
        case .aeropress: "AeroPress"
        case .immersion: "Immersion"
        case .hybrid: "Steep and drain"
        case .moka: "Moka pot"
        case .siphon: "Siphon"
        case .turkish: "Turkish"
        case .coldbrew: "Cold brew"
        case .other: "Other"
        }
    }

    static func label(_ raw: String?) -> String? {
        raw.flatMap { BrewMethod(rawValue: $0)?.label }
    }
}

/// "3:22" for 2020 deciseconds, "0:48" under a minute: brews read as a
/// timer, truncated like the scale's own display (2029 is still "3:22").
func brewClock(_ ds: Int) -> String {
    let s = max(ds, 0) / 10
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

/// A typed brew time in deciseconds: "3:22", "3:22.5", or plain seconds
/// ("202"). Nil for anything else, a seconds part of 60 or more, or zero.
func brewClockInput(_ input: String) -> Int? {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    let parts = text.split(separator: ":", omittingEmptySubsequences: false)
    guard (1...2).contains(parts.count) else { return nil }
    func tenthsOf(_ part: Substring) -> Int? {
        let pieces = part.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count), !pieces[0].isEmpty, pieces[0].count <= 5,
              pieces.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let whole = Int(pieces[0]) else { return nil }
        if pieces.count == 2 {
            guard pieces[1].count == 1, let tenth = Int(pieces[1]) else { return nil }
            return whole * 10 + tenth
        }
        return whole * 10
    }
    let ds: Int
    if parts.count == 2 {
        guard !parts[0].isEmpty, parts[0].count <= 3, parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              let minutes = Int(parts[0]), parts[1].split(separator: ".").first?.count == 2,
              let seconds = tenthsOf(parts[1]), seconds < 600 else { return nil }
        ds = minutes * 600 + seconds
    } else {
        guard let seconds = tenthsOf(parts[0]) else { return nil }
        ds = seconds
    }
    return ds > 0 ? ds : nil
}

/// "3:22" from seconds, truncated like a running timer (no rounding up).
func brewTimer(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.isFinite ? seconds : 0))
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

/// Water ÷ dose (the filter convention), when both are known.
func brewRatio(waterDg: Int?, doseDg: Int?) -> Double? {
    guard let waterDg, let doseDg, waterDg > 0, doseDg > 0 else { return nil }
    return Double(waterDg) / Double(doseDg)
}

/// "1:16.7".
func brewRatioText(_ ratio: Double) -> String {
    "1:" + ratio.formatted(.number.precision(.fractionLength(1)).grouping(.never))
}

/// "15.0" for 150 decigrams.
func brewGrams(_ dg: Int) -> String {
    (Double(dg) / 10).formatted(.number.precision(.fractionLength(1)).grouping(.never))
}

/// "250" for 2500 decigrams, "62.5" for 625: water reads in whole grams when it is one.
func brewWater(_ dg: Int) -> String {
    dg % 10 == 0 ? String(dg / 10) : brewGrams(dg)
}

// MARK: - The next brew

/// The next brew's targets: coffee, water and temperature. Coffee and water
/// come from the recipe when there is one, else from this brewer's own last
/// targets (what was set in Next brew for a brew without a recipe), else
/// 15 g and 250 g. The temperature follows the bag when there is one
/// (`BrewBag`, changed 26 Dec 2026): the temperature set for the newest brew
/// of the bag with this recipe, else the recipe's, else the newest brew of
/// the bag with this method (no recipe, or one without a temperature), else
/// the brewer's own; without a bag, the recipe's, else the brewer's own. A
/// brew's measured water, its time or anything else it measured never
/// becomes a target, and a kettle's reading comes back as what was set for
/// it (`BrewSetTemperatures`); the server's carry-over gives only the
/// brewer, the grind, the prep and the recipe.
struct BrewTargets: Codable, Equatable, Sendable {
    var doseDg: Int?
    var waterDg: Int?
    var waterTempC: Double?

    static let defaultDoseDg = 150
    static let defaultWaterDg = 2500

    /// Each part from the recipe, else the brewer's own target, else the
    /// default; with a bag, the temperature as `BrewBag.temperature` says.
    static func next(recipe: BrewTargets?, own: BrewTargets?, recipeID: String? = nil, method: String? = nil,
                     bag: BrewBag? = nil) -> BrewTargets {
        BrewTargets(doseDg: recipe?.doseDg ?? own?.doseDg ?? defaultDoseDg,
                    waterDg: recipe?.waterDg ?? own?.waterDg ?? defaultWaterDg,
                    waterTempC: bag.map { $0.temperature(recipeID: recipeID, recipeTempC: recipe?.waterTempC,
                                                         method: method, own: own?.waterTempC) }
                        ?? recipe?.waterTempC ?? own?.waterTempC)
    }

    /// Targets worked out again later (a list arrived): they replace the
    /// ones on screen only while those are what was last set (nobody changed
    /// them by hand) and nothing is armed or running; once heating the
    /// smart kettle was started from the screen, the temperature stays.
    static func refreshed(current: BrewTargets, applied: BrewTargets?, next: BrewTargets, busy: Bool,
                          heatStarted: Bool) -> BrewTargets? {
        guard !busy, current == applied else { return nil }
        var next = next
        if heatStarted, current.waterTempC != nil { next.waterTempC = current.waterTempC }
        return next
    }

    /// What a brew leaves as the brewer's own targets: what was set for a
    /// brew without a recipe; a recipe's numbers are the recipe's, not the
    /// person's, so they leave the targets as they were.
    static func own(after brewed: BrewTargets, withRecipe: Bool, before: BrewTargets?) -> BrewTargets? {
        withRecipe ? before : brewed
    }
}

// MARK: - Heating from the Brew screen

/// Heating the smart kettle from the Brew screen holds the temperature
/// there: a late list or a refresh for the same setup doesn't move it while
/// the kettle heats to it. It ends when the kettle is switched off from the
/// screen, reads off after it was seen on, the heat didn't go (refused, or
/// still off after a while), another kettle is picked, or the brew is done.
/// A new bag or brewer while it heats is the person's change: the targets
/// are worked out again, the new temperature goes to the kettle as its
/// target, and the hold is back (`settle`).
struct BrewHeatHold: Equatable, Sendable {
    struct Heat: Equatable, Sendable {
        var kettleID: String
        var seenOn = false
    }

    /// The kettle heating for the screen.
    private(set) var heat: Heat?
    /// The bag or brewer changed while it heated: waiting for the new targets.
    private(set) var changed: Heat?

    /// The temperature stays for this kettle.
    func holds(kettleID: String?) -> Bool { heat != nil && heat?.kettleID == kettleID }

    mutating func started(kettleID: String) {
        heat = Heat(kettleID: kettleID)
        changed = nil
    }

    /// Switched off here, the heat didn't go, another kettle, the brew done.
    mutating func end() { self = BrewHeatHold() }

    /// The heat for this kettle didn't go.
    mutating func failed(kettleID: String) {
        if heat?.kettleID == kettleID || changed?.kettleID == kettleID { end() }
    }

    /// Still off a while after Heat (it never came on).
    mutating func timedOut(kettleID: String) {
        if let heat, heat.kettleID == kettleID, !heat.seenOn { end() }
        if let changed, changed.kettleID == kettleID, !changed.seenOn { end() }
    }

    /// A reading of the kettle on screen: on is noted, off after on ends it.
    mutating func reported(on: Bool?, kettleID: String?) {
        guard let on, let kettleID else { return }
        for path in [\BrewHeatHold.heat, \BrewHeatHold.changed] {
            guard var held = self[keyPath: path], held.kettleID == kettleID else { continue }
            if on {
                held.seenOn = true
                self[keyPath: path] = held
            } else if held.seenOn {
                end()
                return
            }
        }
    }

    /// A new bag or brewer: the targets are worked out again.
    mutating func setupChanged() {
        if let heat { changed = heat }
        heat = nil
    }

    /// The new setup's targets are on screen (or its carry-over failed and
    /// the screen keeps what it shows): true when that temperature goes to
    /// the kettle, which heats for the screen again.
    mutating func settle(kettleID: String?) -> Bool {
        guard let changed else { return false }
        self.changed = nil
        guard changed.kettleID == kettleID else { return false }
        heat = changed
        return true
    }
}

// MARK: - The temperature from the bag

/// A past brew of a bag, as the next brew's temperature needs it: from the
/// server's list (`GET /brews?mode=brew&bean_id`), this device's outbox, or
/// the brew just finished. Deleted and discarded brews aren't among them.
struct BrewTempSource: Codable, Equatable, Sendable {
    let id: String
    let beanID: String?
    let recipeID: String?
    let method: String?
    /// Unix seconds; the newest wins.
    let at: Double
    /// What the brew recorded: the kettle's reading, or what was set.
    let waterTempC: Double?
}

/// What this device set for its brews that recorded the smart kettle's
/// reading instead (92 set, 91.6 recorded), by brew id; the newest 100.
struct BrewSetTemperatures: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let id: String
        let recorded: Double
        let set: Double
    }

    static let limit = 100
    private(set) var entries: [Entry] = []

    init(entries: [Entry] = []) { self.entries = entries }

    /// Kept only when the brew recorded something else than was set.
    mutating func remember(id: String, recorded: Double?, set: Double?) {
        guard let recorded, let set, !Self.same(recorded, set) else { return }
        entries.removeAll { $0.id == id }
        entries.append(Entry(id: id, recorded: recorded, set: set))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// The set temperature, while the brew still says what it recorded: a
    /// temperature corrected later on Pull Web wins.
    func set(for id: String, recorded: Double) -> Double? {
        entries.last { $0.id == id && Self.same($0.recorded, recorded) }?.set
    }

    static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
}

/// A bag's past brews, for the next brew's temperature.
struct BrewBag: Equatable, Sendable {
    let beanID: String
    var brews: [BrewTempSource]
    var known = BrewSetTemperatures()

    /// The temperature that was set for a past brew: this device's own set
    /// value while the record still says what it recorded, else the record
    /// rounded to half a degree (a reading never drifts into a target).
    /// Brews from before 26 Dec 2026 have no entry and count as recorded:
    /// the one pair kept then (`BrewWater.remembered`) says nothing about
    /// which brew it was.
    func setTemperature(_ brew: BrewTempSource) -> Double? {
        guard let recorded = brew.waterTempC else { return nil }
        if let set = known.set(for: brew.id, recorded: recorded) { return set }
        return (recorded * 2).rounded() / 2
    }

    /// The newest brew of this bag that has a temperature and fits.
    private func newest(_ fits: (BrewTempSource) -> Bool) -> BrewTempSource? {
        brews.filter { $0.beanID == beanID && $0.waterTempC != nil && fits($0) }
            .max { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
    }

    /// 1. The newest brew of the bag with this recipe (any brewer): what was
    ///    set for it. 2. The recipe's temperature, so another recipe on the
    ///    bag starts from its own. 3. No recipe, or one without a
    ///    temperature: the newest brew of the bag with this method.
    ///    4. The brewer's own target.
    func temperature(recipeID: String?, recipeTempC: Double?, method: String?, own: Double?) -> Double? {
        if let recipeID, let brew = newest({ $0.recipeID == recipeID }) { return setTemperature(brew) }
        if recipeID != nil, let recipeTempC { return recipeTempC }
        if let method, let brew = newest({ $0.method == method }) { return setTemperature(brew) }
        return own
    }

    /// What's worth keeping on the device for the next time the bag is
    /// picked before the server answers: the newest brew with a temperature
    /// per recipe and per method (all the rules ever read).
    static func kept(_ brews: [BrewTempSource]) -> [BrewTempSource] {
        let dated = brews.filter { $0.waterTempC != nil }.sorted { $0.at != $1.at ? $0.at > $1.at : $0.id > $1.id }
        var recipes = Set<String>(), methods = Set<String>(), kept: [BrewTempSource] = []
        for brew in dated {
            let newRecipe = brew.recipeID.map { recipes.insert($0).inserted } ?? false
            let newMethod = brew.method.map { methods.insert($0).inserted } ?? false
            if newRecipe || newMethod { kept.append(brew) }
        }
        return kept
    }

    /// The bag's brews from every source: the server's list wins over the
    /// outbox for the same id (it may have been corrected), and the brew just
    /// finished counts while it waits in the outbox or the list couldn't be
    /// read, never once the server's list leaves it out (deleted there).
    static func merged(server: [BrewTempSource]?, cached: [BrewTempSource], outbox: [BrewTempSource],
                       finished: BrewTempSource?) -> [BrewTempSource] {
        var all = server ?? cached
        var ids = Set(all.map(\.id))
        for brew in outbox where ids.insert(brew.id).inserted { all.append(brew) }
        if let finished, server == nil || outbox.contains(where: { $0.id == finished.id }),
           ids.insert(finished.id).inserted {
            all.append(finished)
        }
        return all
    }
}

/// What the brewer and recipe pickers list after their "None" row, on the
/// watch, iPhone and iPad alike: the live ones in the server's order (by
/// name; recipes by method, then name), and the picked one even when it is
/// archived, where the server has it (archived last).
func brewChoices<Item>(_ items: [Item], selected: String?, id: (Item) -> String,
                       archived: (Item) -> Bool) -> [Item] {
    items.filter { !archived($0) || id($0) == selected }
}

/// A recipe fits the next brew when it is written for the brewer's method
/// (`recipe.method == brewer.method`). With no method chosen every recipe
/// fits. The recipe pickers list only fitting ones, after "No recipe".
func brewRecipeFits(_ recipeMethod: String, method: String?) -> Bool {
    guard let method, !method.isEmpty else { return true }
    return recipeMethod == method
}

// MARK: - The time against the last comparable brew

/// A past brew to compare the time with: the same bag, brewer and recipe
/// (no recipe matches only no recipe). Dose and water don't matter, as for
/// a shot's last time on the bag.
struct BrewComparable: Equatable, Sendable {
    let id: String
    let beanID: String?
    let brewerID: String?
    let recipeID: String?
    /// Unix seconds; the newest wins.
    let at: Double
    let durationDs: Int

    /// The newest brew like this one, if any. Without a bag nothing compares.
    static func previous(_ brews: [BrewComparable], beanID: String?, brewerID: String?,
                         recipeID: String?) -> BrewComparable? {
        guard let beanID else { return nil }
        return brews
            .filter { $0.beanID == beanID && $0.brewerID == brewerID && $0.recipeID == recipeID && $0.durationDs > 0 }
            .max { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
    }
}

/// This brew's time against the previous one, in whole seconds as the
/// clocks show them (both truncated, like the scale): nil when there is
/// nothing to compare or the clocks read the same.
func brewTimeDifference(_ durationDs: Int?, previous: Int?) -> Int? {
    guard let durationDs, let previous, durationDs > 0, previous > 0 else { return nil }
    let difference = durationDs / 10 - previous / 10
    return difference == 0 ? nil : difference
}

/// "+12 s", "−8 s" under a minute; "+1:05" from a minute (a real minus, as
/// for a shot). The value and its unit, for PullMetric.
func brewDifferenceText(_ seconds: Int) -> (value: String, unit: String) {
    let sign = seconds > 0 ? "+" : "\u{2212}"
    let s = abs(seconds)
    if s < 60 { return (sign + String(s), "s") }
    return (sign + "\(s / 60):" + String(format: "%02d", s % 60), "")
}

/// "12 seconds longer than the last brew like it".
func brewDifferenceSpoken(_ seconds: Int) -> String {
    let s = abs(seconds)
    let amount = s < 60 ? "\(s) seconds" : "\(s / 60) minutes \(s % 60) seconds"
    return "\(amount) \(seconds > 0 ? "longer" : "shorter") than the last brew like it"
}

// MARK: - Recipe cues

/// One cue from a recipe's text: a line that starts with a time.
struct BrewCue: Codable, Equatable, Sendable {
    /// When it is due, seconds from the start.
    let atS: Int
    /// "to 150 g" in the line: the scale weight to reach, as written.
    let toG: Double?
    /// The line without its time.
    let text: String

    /// The cues in a recipe's text, in time order (`brew::cues`). A cue is a
    /// line that starts with `m:ss`, optionally after a dash or bullet;
    /// "to 150 g" in it is the weight to reach. Every other line is a note.
    static func parse(_ text: String) -> [BrewCue] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .compactMap { cue(String($0)) }
            .enumerated()
            .sorted { ($0.element.atS, $0.offset) < ($1.element.atS, $1.offset) }
            .map(\.element)
    }

    private static func cue(_ line: String) -> BrewCue? {
        var l = Substring(line.trimmingCharacters(in: .whitespaces))
        while let first = l.first, "-*•·".contains(first) { l = l.dropFirst() }
        l = Substring(l.trimmingCharacters(in: .whitespaces))
        let split = l.firstIndex(where: \.isWhitespace)
        var time = split.map { l[..<$0] } ?? l
        let rest = split.map { l[$0...] } ?? ""
        while let last = time.last, ",.:-–".contains(last) { time = time.dropLast() }
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let m = parts.first, let s = parts.last,
              !m.isEmpty, m.count <= 2, s.count == 2,
              m.allSatisfy(\.isASCIIDigit), s.allSatisfy(\.isASCIIDigit),
              let minutes = Int(m), let seconds = Int(s), seconds < 60 else { return nil }
        var text = Substring(rest.trimmingCharacters(in: .whitespaces))
        while let first = text.first, "-–:".contains(first) { text = text.dropFirst() }
        let clean = text.trimmingCharacters(in: .whitespaces)
        return BrewCue(atS: minutes * 60 + seconds, toG: grams(clean), text: clean)
    }

    /// "to 150 g", "to 150g", "to 62.5 g", "to 200 grams" → the number.
    static func grams(_ text: String) -> Double? { toGrams(text)?.value }

    private static func toGrams(_ text: String) -> (value: Double, range: Range<String.Index>)? {
        let lower = text.lowercased()
        guard lower.count == text.count else { return nil }
        var search = lower.startIndex
        while let hit = lower.range(of: "to ", range: search..<lower.endIndex) {
            var i = hit.upperBound
            while i < lower.endIndex, lower[i] == " " { i = lower.index(after: i) }
            let numberStart = i
            while i < lower.endIndex, lower[i].isASCIIDigit || lower[i] == "." || lower[i] == "," {
                i = lower.index(after: i)
            }
            let number = lower[numberStart..<i]
            var unit = i
            while unit < lower.endIndex, lower[unit] == " " { unit = lower.index(after: unit) }
            let after = lower[unit...]
            var unitEnd: String.Index?
            if after.hasPrefix("gram") {
                var e = unit
                while e < lower.endIndex, lower[e].isLetter { e = lower.index(after: e) }
                unitEnd = e
            } else if after.hasPrefix("g") {
                let next = lower.index(after: unit)
                if next == lower.endIndex || !lower[next].isLetter { unitEnd = next }
            }
            if !number.isEmpty, let unitEnd,
               let value = Double(number.replacingOccurrences(of: ",", with: ".")) {
                return (value, numberStart..<unitEnd)
            }
            search = hit.upperBound
        }
        return nil
    }

    /// A cue's weight for another amount of water (`brew::scaled`): the
    /// recipe was written for `recipeWaterG`, the brew uses `waterG`.
    /// Rounded to whole grams.
    static func scaled(_ toG: Double, recipeWaterG: Double?, waterG: Double?) -> Double {
        guard let recipeWaterG, let waterG, recipeWaterG > 0, waterG > 0 else { return toG }
        return (toG * waterG / recipeWaterG).rounded()
    }

    /// The weight to reach for this brew, scaled.
    func target(recipeWaterG: Double?, waterG: Double?) -> Double? {
        toG.map { Self.scaled($0, recipeWaterG: recipeWaterG, waterG: waterG) }
    }

    /// The line with its weight scaled: "to 150 g, swirl" → "to 120 g, swirl".
    func display(recipeWaterG: Double?, waterG: Double?) -> String {
        guard let found = Self.toGrams(text), let target = target(recipeWaterG: recipeWaterG, waterG: waterG),
              target != found.value else { return text }
        let grams = target.rounded() == target ? String(Int(target)) : String(target)
        return text.replacingCharacters(in: found.range, with: "\(grams) g")
    }

    /// The cue due at `elapsed` seconds: the last one whose time has come.
    static func current(_ cues: [BrewCue], elapsed: Double) -> Int? {
        cues.lastIndex { Double($0.atS) <= elapsed }
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

// MARK: - What a filter curve says

/// One pour: the smoothed weight rising faster than 1 g/s.
struct BrewPour: Equatable, Sendable {
    let startDs: Int
    let endDs: Int
    /// Weight at its start and end, 0.1 g.
    let fromDg: Int
    let toDg: Int
}

/// Where the scale held still, and the water poured from that (`brew::settled`, `brew::water_dg`).
enum BrewSettle {
    /// A pour raises the settled weight by at least 3 g.
    static let raisesDg = 30
    /// Settled: within 0.5 g ...
    static let stillDg = 5
    /// ... for at least 1.5 s.
    static let stillDs = 15

    /// Where the scale held still, in time order; the weight is the stretch's last reading.
    static func settled(_ samples: [BrewSample]) -> [(startDs: Int, endDs: Int, weightDg: Int)] {
        var out: [(Int, Int, Int)] = []
        var i = 0
        while i < samples.count {
            var lo = samples[i].w, hi = samples[i].w
            var j = i
            while j + 1 < samples.count {
                let w = samples[j + 1].w
                if max(w, hi) - min(w, lo) > stillDg { break }
                lo = min(lo, w); hi = max(hi, w); j += 1
            }
            if samples[j].t - samples[i].t >= stillDs {
                out.append((samples[i].t, samples[j].t, samples[j].w))
                i = j + 1
            } else {
                i += 1
            }
        }
        return out
    }

    /// Water poured by the stop: the last settled weight near the most (water
    /// poured never goes down; a brewer lifted off settles lower, a swirl's
    /// spike never settles), or the stop's weight when higher by a pour's worth
    /// (still pouring). Nothing settled: the stop's weight, or the most read
    /// when the stop's is lower by over 5 g.
    static func waterDg(_ samples: [BrewSample]) -> Int? {
        guard let last = samples.last?.w, let most = samples.map(\.w).max() else { return nil }
        let still = settled(samples)
        let water: Int
        if let top = still.map(\.weightDg).max(), let w = still.last(where: { $0.weightDg >= top - stillDg })?.weightDg {
            water = last < w + raisesDg ? w : last
        } else {
            water = last < most - 50 ? most : last
        }
        return water > 0 ? water : nil
    }
}

/// Pours, bloom, drawdown and pour rate from a curve (`brew::facts`).
struct BrewFacts: Equatable, Sendable {
    var pours: [BrewPour] = []
    /// Seconds until the second pour, and the first pour's water (0.1 g).
    var bloom: (seconds: Int, waterDg: Int)?
    var drawdownDs: Int?
    var pourRate: Double?
    var peakRate: Double?

    static func == (a: BrewFacts, b: BrewFacts) -> Bool {
        a.pours == b.pours && a.bloom?.seconds == b.bloom?.seconds && a.bloom?.waterDg == b.bloom?.waterDg &&
            a.drawdownDs == b.drawdownDs && a.pourRate == b.pourRate && a.peakRate == b.peakRate
    }

    static let pouring = 1.0

    /// Slope in g/s over ±1 s around each sample (`curve::flow_series`).
    static func flow(_ samples: [BrewSample]) -> [(t: Int, rate: Double)] {
        var out: [(Int, Double)] = []
        out.reserveCapacity(samples.count)
        var lo = 0, hi = 0
        for sample in samples {
            while lo < samples.count, samples[lo].t < sample.t - 10 { lo += 1 }
            while hi < samples.count, samples[hi].t <= sample.t + 10 { hi += 1 }
            let window = samples[lo..<hi]
            guard window.count >= 3, let first = window.first, let last = window.last, last.t - first.t >= 3 else { continue }
            let n = Double(window.count)
            let mt = window.reduce(0.0) { $0 + Double($1.t) } / n
            let mw = window.reduce(0.0) { $0 + Double($1.w) } / n
            var num = 0.0, den = 0.0
            for p in window {
                num += (Double(p.t) - mt) * (Double(p.w) - mw)
                den += (Double(p.t) - mt) * (Double(p.t) - mt)
            }
            guard den > 0 else { continue }
            out.append((sample.t, ((num / den) * 100).rounded() / 100))
        }
        return out
    }

    init() {}

    init(samples: [BrewSample], stopDs: Int) {
        let flow = Self.flow(samples)
        guard flow.count >= 2 else { return }
        func weight(at t: Int) -> Int {
            samples.last(where: { $0.t <= t })?.w ?? samples.first?.w ?? 0
        }
        var raw: [BrewPour] = []
        var open: Int?
        for (t, f) in flow {
            switch (open, f > Self.pouring) {
            case (nil, true): open = t
            case let (s?, false):
                raw.append(BrewPour(startDs: s, endDs: t, fromDg: weight(at: s), toDg: weight(at: t)))
                open = nil
            default: break
            }
        }
        if let s = open, let t = flow.last?.t {
            raw.append(BrewPour(startDs: s, endDs: t, fromDg: weight(at: s), toDg: weight(at: t)))
        }
        // A bump of the table is not a pour; nor is a rise the settled weight
        // doesn't keep (a swirl, the brewer lifted and set back): `before` is the
        // most settled by the pour's start, `after` the first stretch begun since
        // that reaches past its end (the stop's weight if none). Pours split by a
        // short dip are one.
        let still = BrewSettle.settled(samples)
        let lastW = samples.last?.w ?? 0
        func before(_ p: BrewPour) -> Int { still.filter { $0.startDs <= p.startDs }.map(\.weightDg).max() ?? 0 }
        func after(_ p: BrewPour) -> Int { still.first { $0.startDs > p.startDs && $0.endDs >= p.endDs }?.weightDg ?? lastW }
        raw = raw.filter { $0.endDs - $0.startDs >= 10 || $0.toDg - $0.fromDg >= 30 }
        raw = raw.filter { after($0) - before($0) >= BrewSettle.raisesDg }
        var merged: [BrewPour] = []
        for p in raw {
            if let last = merged.last, p.startDs - last.endDs < 15 {
                merged[merged.count - 1] = BrewPour(startDs: last.startDs, endDs: p.endDs, fromDg: last.fromDg, toDg: p.toDg)
            } else {
                merged.append(p)
            }
        }
        pours = merged
        let stop = stopDs > 0 ? stopDs : (samples.last?.t ?? 0)
        if merged.count >= 2 { bloom = (merged[1].startDs / 10, merged[0].toDg - merged[0].fromDg) }
        drawdownDs = merged.last.map { stop - $0.endDs }.flatMap { $0 > 0 ? $0 : nil }
        let pouredDs = merged.reduce(0) { $0 + $1.endDs - $1.startDs }
        let pouredDg = merged.reduce(0) { $0 + $1.toDg - $1.fromDg }
        pourRate = pouredDs >= 10 ? ((Double(pouredDg) / Double(pouredDs)) * 100).rounded() / 100 : nil
        // The fastest pour: only flow inside a pour, so a swirl's rise doesn't count.
        peakRate = flow.filter { f in merged.contains { $0.startDs <= f.t && f.t <= $0.endDs } }.map(\.rate).max()
    }
}

// MARK: - A running brew

/// One scale reading: 0.1 s from the start, 0.1 g on the scale.
struct BrewSample: Codable, Equatable, Sendable {
    let t: Int
    let w: Int
}

/// A tap during the brew (`brew::MARKS`).
struct BrewMark: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case bloom, firstDrip = "first_drip", press, drawdown

        var label: String {
            switch self {
            case .bloom: "Bloom"
            case .firstDrip: "First drip"
            case .press: "Press"
            case .drawdown: "Drawdown"
            }
        }
    }

    let t: Int
    let kind: Kind
}

/// A brew from the hold to the stop: wall-clock start and stop (so a
/// suspended watch still gets the time right), the scale's readings, and
/// the optional armed start ("start on first pour").
struct BrewRun: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case armed, running, stopped }

    enum ArmedOutcome: Equatable {
        case waiting
        /// A vessel was set down (a jump of over 100 g): tare again.
        case retare
        /// A real pour began at this time: the brew starts from there.
        case start(Date)
    }

    /// Net weight above this, still rising, starts an armed brew.
    static let pourThreshold = 2.0
    /// The rise has to last this long.
    static let riseSpan: TimeInterval = 0.5
    /// One reading jumping this much is a vessel, not a pour.
    static let vesselJump = 100.0
    /// Or this much within a third of a second.
    static let quickJump = 30.0
    /// An armed brew without a pour disarms after this.
    static let armedLimit: TimeInterval = 120
    /// The server's caps: 6000 samples, 60 minutes.
    static let uploadLimit = 6000
    static let maximumDs = 36000
    /// Kept while running: 60 minutes at 10 Hz.
    static let keepLimit = 36000

    private(set) var phase: Phase
    private(set) var armedAt: Date?
    private(set) var startedAt: Date?
    private(set) var stoppedAt: Date?
    private(set) var samples: [BrewSample] = []
    private(set) var marks: [BrewMark] = []
    /// Readings gone missing: gaps of more than 2.5 intervals.
    private(set) var missingSamples = 0
    /// The scale's interval, 0.1 s for the Bookoo.
    let intervalDs: Int
    private var armedReadings: [(at: Date, grams: Double)] = []
    /// Added to every reading after the scale restarted mid-brew (it comes
    /// back tared to zero with the brewer still on it), 0.1 g.
    private(set) var offsetDg = 0
    /// The scale restarted mid-brew and the weight was carried over.
    private(set) var scaleRestarted = false
    /// The scale came back after a loss; the next reading says whether it
    /// kept its tare (a plain dropout) or restarted at zero.
    private var reconnectWeightDg: Int?
    /// Right after a tare the scale may still send the old weight for a
    /// moment; readings are skipped until one reads near zero.
    private var tareUntil: Date?

    private init(phase: Phase, intervalDs: Int) {
        self.phase = phase
        self.intervalDs = max(1, intervalDs)
    }

    static func started(at date: Date, tared: Bool, intervalDs: Int = 1) -> BrewRun {
        var run = BrewRun(phase: .running, intervalDs: intervalDs)
        run.startedAt = date
        if tared { run.tareUntil = date.addingTimeInterval(1.5) }
        return run
    }

    static func armed(at date: Date, intervalDs: Int = 1) -> BrewRun {
        var run = BrewRun(phase: .armed, intervalDs: intervalDs)
        run.armedAt = date
        run.tareUntil = date.addingTimeInterval(1.5)
        return run
    }

    var running: Bool { phase == .running }

    /// Seconds since the start (0 while armed), stopping at the stop.
    func elapsed(at date: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, (stoppedAt ?? date).timeIntervalSince(startedAt))
    }

    var durationDs: Int? {
        guard let startedAt, let stoppedAt else { return nil }
        return min(Self.maximumDs, max(1, Int((stoppedAt.timeIntervalSince(startedAt) * 10).rounded())))
    }

    func armedTooLong(at date: Date) -> Bool {
        phase == .armed && (armedAt.map { date.timeIntervalSince($0) >= Self.armedLimit } ?? false)
    }

    private mutating func skipAfterTare(_ grams: Double, at date: Date) -> Bool {
        guard let until = tareUntil else { return false }
        if abs(grams) < 1 || date >= until {
            tareUntil = nil
            return false
        }
        return true
    }

    /// The scale was tared again (after a vessel was set down while armed).
    mutating func tared(at date: Date) {
        armedReadings.removeAll()
        tareUntil = date.addingTimeInterval(1.5)
    }

    /// A reading while armed: starts the brew on a real pour, backdated to
    /// where the rise began, so the first second of the pour isn't lost.
    mutating func armedReading(grams: Double, at date: Date) -> ArmedOutcome {
        guard phase == .armed, grams.isFinite else { return .waiting }
        if skipAfterTare(grams, at: date) { return .waiting }
        if let previous = armedReadings.last {
            let jump = grams - previous.grams
            let quick = date.timeIntervalSince(previous.at) <= 0.35
            // No kettle pours 30 g in a tenth of a second: that is a cup or a
            // brewer set down. Tare again instead of starting.
            if jump > Self.vesselJump || (quick && jump > Self.quickJump) {
                tared(at: date)
                return .retare
            }
        }
        armedReadings.append((date, grams))
        armedReadings.removeAll { date.timeIntervalSince($0.at) > 5 }
        guard grams > Self.pourThreshold else { return .waiting }
        let base = armedReadings.lastIndex { $0.grams <= 0.5 }
        let rise = base.map { armedReadings.index(after: $0) } ?? armedReadings.startIndex
        guard rise < armedReadings.endIndex else { return .waiting }
        let riseStart = base.map { armedReadings[$0].at } ?? armedReadings[rise].at
        guard date.timeIntervalSince(armedReadings[rise].at) >= Self.riseSpan else { return .waiting }
        // Still rising, at 0.8 g/s or more: a kettle, not drift or a drip.
        let quarter = armedReadings.last { date.timeIntervalSince($0.at) >= Self.riseSpan / 2 }
        let half = armedReadings.last { date.timeIntervalSince($0.at) >= Self.riseSpan }
        guard let quarter, let half, grams - quarter.grams >= 0.2, grams - half.grams >= 0.4 else { return .waiting }
        let carried = armedReadings.filter { $0.at >= riseStart }
        phase = .running
        startedAt = riseStart
        armedReadings.removeAll()
        for reading in carried { append(reading.grams, at: reading.at) }
        return .start(riseStart)
    }

    /// Readings this close to zero after a reconnect, with at least this
    /// much on the scale before, mean the scale restarted and tared itself.
    static let restartZero = 2.0
    static let restartMinimumDg = 50

    /// A reading while running: kept with its time from the start.
    mutating func reading(grams: Double, at date: Date) {
        guard phase == .running, grams.isFinite else { return }
        if skipAfterTare(grams, at: date) { return }
        if let before = reconnectWeightDg {
            reconnectWeightDg = nil
            // Power-cycled: back at zero with the brewer still on it. Carry the
            // weight over. A dropout in reach keeps its tare: nothing to add.
            if before >= Self.restartMinimumDg, abs(grams) < Self.restartZero {
                offsetDg = before
                scaleRestarted = true
            }
        }
        append(grams + Double(offsetDg) / 10, at: date)
    }

    /// The scale connected again after it was lost during the brew.
    mutating func scaleReconnected() {
        guard phase == .running, let last = samples.last?.w else { return }
        reconnectWeightDg = last
    }

    private mutating func append(_ grams: Double, at date: Date) {
        guard let startedAt, date >= startedAt, samples.count < Self.keepLimit else { return }
        let t = Int((date.timeIntervalSince(startedAt) * 10).rounded())
        guard t <= Self.maximumDs else { return }
        if let last = samples.last {
            guard t > last.t else { return }
            let gap = t - last.t
            if Double(gap) > Double(intervalDs) * 2.5 {
                missingSamples += Int((Double(gap) / Double(intervalDs)).rounded()) - 1
            }
        }
        samples.append(BrewSample(t: t, w: Int((grams * 10).rounded())))
    }

    mutating func mark(_ kind: BrewMark.Kind, at date: Date) {
        guard phase == .running, let startedAt, marks.count < 50 else { return }
        let t = min(Self.maximumDs, max(0, Int((date.timeIntervalSince(startedAt) * 10).rounded())))
        marks.append(BrewMark(t: t, kind: kind))
        marks.sort { $0.t < $1.t }
    }

    mutating func stop(at date: Date) {
        guard phase == .running else { return }
        phase = .stopped
        stoppedAt = date
        if let duration = durationDs { samples.removeAll { $0.t > duration + 30 } }
    }

    /// Readings the scale should have sent: received plus missing.
    var samplesTotal: Int { samples.isEmpty ? 0 : samples.count + missingSamples }

    /// The scale weight now (the last reading), 0.1 g.
    var weightDg: Int? { samples.last?.w }

    /// The most the scale read, 0.1 g.
    var peakDg: Int? { samples.map(\.w).max() }

    /// Whether the scale saw a pour: the net weight passed the start's 2 g.
    var poured: Bool { (peakDg ?? 0) > Int(Self.pourThreshold * 10) }

    /// The water poured: the last settled weight near the most, so neither a
    /// swirl's spike nor a brewer lifted off before the stop counts
    /// (`BrewSettle.waterDg`).
    var waterDg: Int? { BrewSettle.waterDg(samples) }

    /// The curve for the upload: at most 6000 samples, every k-th, the last kept.
    func uploadSamples(limit: Int = BrewRun.uploadLimit) -> [BrewSample] {
        guard samples.count > limit, limit > 1 else { return samples }
        let step = Int((Double(samples.count) / Double(limit - 1)).rounded(.up))
        var out = stride(from: 0, to: samples.count, by: step).map { samples[$0] }
        if out.last != samples.last, let last = samples.last {
            if out.count >= limit { out.removeLast() }
            out.append(last)
        }
        return out
    }

    /// The upload's `samples_total` after thinning: the same share as received.
    func uploadTotal(limit: Int = BrewRun.uploadLimit) -> Int {
        let sent = uploadSamples(limit: limit).count
        guard samples.count > 0 else { return 0 }
        return max(sent, Int((Double(samplesTotal) * Double(sent) / Double(samples.count)).rounded()))
    }

    static func == (a: BrewRun, b: BrewRun) -> Bool {
        a.phase == b.phase && a.armedAt == b.armedAt && a.startedAt == b.startedAt && a.stoppedAt == b.stoppedAt &&
            a.samples == b.samples && a.marks == b.marks && a.missingSamples == b.missingSamples
    }
}

/// A new record id: 15 characters [a-z0-9], as pull-web wants from the app.
func newRecordID() -> String {
    let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
    var generator = SystemRandomNumberGenerator()
    return String((0..<15).map { _ in alphabet[Int(generator.next(upperBound: UInt64(alphabet.count)))] })
}

// MARK: A limit on a wait

/// A task's value when it comes within `limit`, else nil at the limit; the
/// task itself carries on (its value can still be awaited). Nil at once when
/// the caller is cancelled.
func value<Value: Sendable>(of task: Task<Value?, Never>, within limit: Duration) async -> Value? {
    let first = FirstValue<Value?>()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            first.wait(continuation)
            let timer = Task {
                try? await Task.sleep(for: limit)
                first.give(nil)
            }
            Task {
                let value = await task.value
                timer.cancel()
                first.give(value)
            }
        }
    } onCancel: {
        first.give(nil)
    }
}

/// Resumes its continuation once, with whichever value comes first (one
/// that comes before the continuation waits is kept for it).
private final class FirstValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var early: [Value] = []
    private var given = false

    func wait(_ continuation: CheckedContinuation<Value, Never>) {
        lock.lock()
        if let value = early.first {
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func give(_ value: Value) {
        lock.lock()
        guard !given else { lock.unlock(); return }
        given = true
        guard let continuation else {
            early = [value]
            lock.unlock()
            return
        }
        self.continuation = nil
        lock.unlock()
        continuation.resume(returning: value)
    }
}
