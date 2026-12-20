import Foundation

/// The two modes of the ready screen: Pull is espresso (the ShotStopper and
/// the hub), Brew is every other method (the phone or watch and the scale).
enum PullMode: String, CaseIterable, Codable, Sendable {
    case pull, brew

    /// The live mode, an action: "Pull", "Brew".
    var title: String { self == .pull ? "Pull" : "Brew" }
    /// The kind of a record or a list: "Espresso", "Filter" (list filters,
    /// the add form's switch).
    var kindTitle: String { self == .pull ? "Espresso" : "Filter" }
    /// The server's `mode` filter on `/brews`.
    var apiValue: String { rawValue }
}

struct WebBean: Codable, Identifiable {
    struct Roaster: Codable { let name: String }
    struct Artwork: Codable, Identifiable {
        let url: String
        private var serverID: String?
        var recordID: String? {
            guard let path = URLComponents(string: url)?.path.split(separator: "/"),
                  path.count == 2, path[0] == "files" else { return nil }
            return serverID ?? String(path[1])
        }
        var id: String { url }

        private enum CodingKeys: String, CodingKey {
            case url
            case serverID = "id"
        }
    }

    let id: String
    let name: String
    let origin: String?
    let targetG: Int?
    let doseDg: Int?
    let lastGrind: String?
    let createdAt: Int?
    let lastPulledAt: Int?
    let roaster: Roaster?
    let cutout: Artwork?
    let cover: Artwork?

    var archivedAt: Int?
    var roastDate: String?
    var bagG: Int?
    var roastLevel: String?
    var restDays: [Int]?
    var restWindow: [Int]?
    /// Time in the freezer (Pull Web, 10 Dec 2026): `until` nil while still frozen.
    var freeze: Freeze?
    var url: String?
    var note: String?
    /// What's left of the bag (Pull Web, 16 Dec 2026): grams (nil without a
    /// bag size), shot and brew counts by how the bag is used, and the hub's
    /// own line for it ("112 g left · about 6 shots or 7 brews", "" when
    /// there's nothing to say). Older hubs send only `shots_left`.
    var gramsLeft: Double?
    var shotsLeft: Int?
    var brewsLeft: Int?
    var leftText: String?
    /// The bag's latest shot (0.1 s), as the hub gets it; null without one.
    var lastShotDs: Int?
    var photos: [Artwork]?
    /// Espresso shots of this bag (Pull mode).
    var shots: Int?
    /// Filter brews of this bag (Brew mode), and when the last one was made.
    var brews: Int?
    var lastBrewedAt: Int?
    /// The bag's latest filter brew (Pull Web, 20 Dec 2026), for the bean
    /// page's Filter figures; nil without one or from an older server.
    var lastBrew: LastBrew?

    // Bag details (Pull Web, 12 Dec 2026). All optional so a missing key
    // (an older server, an older cache) reads as empty, nil or false; read
    // them through the accessors in the extension below.
    var originOwn: String?
    var aromatics: [String]?
    var country: String?
    var region: String?
    var farm: String?
    var farmer: String?
    var variety: String?
    var processing: String?
    var elevation: String?
    /// "espresso", "filter", "omni" or nil.
    var roastingType: String?
    var decaffeinated: Bool?
    /// The owner's rating of the bag, whole drops 1–5 like a shot's.
    var rating: Int?
    /// What the bag cost, two decimals (shown in €).
    var price: Double?
    /// The roaster's score, one decimal, 0–100.
    var cupScore: Double?

    var artwork: Artwork? { cutout ?? cover }

    /// The "Left" line: the hub's text when it sends one (nil when empty),
    /// else grams, else an older hub's shot estimate.
    var leftLine: String? {
        if let leftText { return leftText.isEmpty ? nil : leftText }
        if let gramsLeft { return "\(Int(gramsLeft)) g left" }
        if let shotsLeft { return "About \(shotsLeft) shots" }
        return nil
    }
    var subtitle: String {
        [roaster?.name, originLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    struct LastBrew: Codable, Equatable {
        let id: String
        /// Unix seconds.
        let at: Int
        let method: String
        let brewer: String?
        let doseDg: Int?
        let waterDg: Int?
        let grind: String?
    }

    /// The bean page's Espresso figures, as Pull Web: a bag with shots, or
    /// one roasted for espresso, for both or for nothing in particular.
    var showsEspressoFigures: Bool {
        (shots ?? 0) > 0 || roastingType == nil || roastingType == "espresso" || roastingType == "omni"
    }

    struct Freeze: Codable, Equatable {
        var from: String
        var until: String?
    }
}

/// Freezer days, as `pull_domain::roast` counts them: with roast day R,
/// freeze F..U (U = today while still frozen) and today T, the frozen days are
/// max(0, min(U, T) − max(F, R)). Frozen now: F <= T and no U, or U > T (the
/// thaw day itself is not frozen). Frozen bags are off the hub.
extension WebBean {
    static func day(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static var today: Date { Calendar.current.startOfDay(for: .now) }

    var frozenNow: Bool {
        guard let freeze, let from = Self.day(freeze.from), from <= Self.today else { return false }
        return Self.day(freeze.until).map { $0 > Self.today } ?? true
    }

    /// Today as Pull Web's "YYYY-MM-DD", the local calendar day.
    static var todayISO: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The bag page's quick freezer button (Pull Web's `freeze_action`).
    enum FreezeAction {
        case freeze, thaw

        var title: String { self == .freeze ? "Freeze" : "Thaw" }
        var done: String { self == .freeze ? "Frozen" : "Thawed" }
        var systemImage: String { self == .freeze ? "snowflake" : "sun.max" }
        var help: String {
            self == .freeze
                ? "Into the freezer today: the resting window pauses and it stays off the hub"
                : "Out of the freezer today: the resting window carries on"
        }
    }

    /// Thaw while it's in the freezer, Freeze if it never was. A bag thawed
    /// already (or with a freeze still to come) keeps its one freeze, which
    /// the edit screen changes, and a finished bag gets neither.
    var freezeAction: FreezeAction? {
        if archivedAt != nil { return nil }
        if frozenNow { return .thaw }
        return freeze == nil ? .freeze : nil
    }

    /// The PATCH body for `action`: Freeze goes in today, Thaw comes out
    /// today and keeps the day it went in.
    func freezeFields(_ action: FreezeAction) -> [String: Any]? {
        let today = Self.todayISO
        switch action {
        case .freeze:
            guard freeze == nil else { return nil }
            return ["freeze": ["from": today, "until": NSNull()]]
        case .thaw:
            guard frozenNow, let from = freeze?.from else { return nil }
            return ["freeze": ["from": from, "until": today]]
        }
    }

    var frozenDays: Int {
        guard let freeze, let from = Self.day(freeze.from) else { return 0 }
        let start = max(from, Self.day(roastDate) ?? from)
        let end = min(Self.day(freeze.until) ?? Self.today, Self.today)
        return max(0, Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0)
    }

    /// Where the bag is in its espresso window today, as `pull_domain::roast::Rest`.
    enum Rest: Equatable {
        case resting(readyIn: Int)
        case window(daysLeft: Int)
        case past
        case frozen

        /// "Resting, ready in 3 days", "In its window, 5 days left", "Past its best".
        var label: String {
            let days = { (n: Int) in n == 1 ? "1 day" : "\(n) days" }
            switch self {
            case .resting(let n): return "Resting, ready in \(days(n))"
            case .window(0): return "In its window, last day"
            case .window(let n): return "In its window, \(days(n)) left"
            case .past: return "Past its best"
            case .frozen: return "Frozen"
            }
        }
    }

    /// Needs a roast date on or before today and a window (its own, else its
    /// degree's); days in the freezer don't count (`rest_today`).
    var rest: Rest? {
        guard let window = restDays, window.count == 2, let age = restAge else { return nil }
        if frozenNow { return .frozen }
        if age < window[0] { return .resting(readyIn: window[0] - age) }
        if age <= window[1] { return .window(daysLeft: window[1] - age) }
        return .past
    }

    /// Days off roast that count towards resting (freezer days left out).
    var restAge: Int? {
        guard let roast = Self.day(roastDate),
              let off = Calendar.current.dateComponents([.day], from: roast, to: Self.today).day,
              off >= 0 else { return nil }
        return max(0, off - frozenDays)
    }

    /// "· frozen" while in the freezer, "· 9 days frozen" after (Pull Web's list).
    var freezeNote: String? {
        if frozenNow { return "frozen" }
        switch frozenDays {
        case 0: return nil
        case 1: return "1 day frozen"
        case let n: return "\(n) days frozen"
        }
    }
}

/// The Beans list's order, as Pull Web's `pull_domain::lineup`: bags with a
/// shot first, the one pulled last on top; then bags without one, the
/// readiest first (in their window by days left, resting by days to go,
/// frozen, past their best, then undated, added last first). Ties: roast
/// date (older first, none last), then name.
extension WebBean {
    static func lineup(_ beans: [WebBean]) -> [WebBean] {
        beans.sorted { a, b in
            let (ka, kb) = (a.lineupKey, b.lineupKey)
            if ka.open != kb.open { return ka.open }
            if ka.rank != kb.rank { return ka.rank < kb.rank }
            if ka.value != kb.value { return ka.value < kb.value }
            switch (a.roastDate, b.roastDate) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.name.lowercased() < b.name.lowercased()
            }
        }
    }

    /// Open bags rank by last pull (newest first); the rest by readiness.
    private var lineupKey: (open: Bool, rank: Int, value: Int) {
        if let lastPulledAt { return (true, 0, -lastPulledAt) }
        switch rest {
        case .window(let left): return (false, 0, left)
        case .resting(let readyIn): return (false, 1, readyIn)
        case .frozen: return (false, 2, 0)
        case .past: return (false, 3, pastDays)
        case nil: return (false, 4, -(createdAt ?? 0))
        }
    }

    /// Days past the window's end (only meaningful for `.past`).
    private var pastDays: Int {
        guard let window = restDays, window.count == 2, let roast = Self.day(roastDate),
              let off = Calendar.current.dateComponents([.day], from: roast, to: Self.today).day else { return 0 }
        return off - frozenDays - window[1]
    }
}

/// The Ready carousel's order, the same on the phone, the watch and the hub.
/// It runs outward from the middle, where new bags (no shot yet) meet opened
/// ones: the readiest are next to each other, so swiping away from the
/// middle in either direction reaches bags that are ready later. Left of
/// the middle: new bags, the earliest ready nearest, bags without a roast
/// date or window at the far left. Right: opened bags the same way, undated
/// at the far right. Frozen and finished bags stay off. Ties: roast date
/// (older nearer), added (older nearer), name.
extension WebBean {
    /// Which mode's carousel shows the bag: Pull espresso, omni and untyped
    /// bags; Brew filter, omni and untyped ones.
    func fits(_ mode: PullMode) -> Bool {
        switch roastingType {
        case "espresso": mode == .pull
        case "filter": mode == .brew
        default: true
        }
    }

    var hasBrews: Bool { brews.map { $0 > 0 } ?? (lastBrewedAt != nil) }

    /// Opened in this mode: a shot for Pull, a brew for Brew.
    func opened(in mode: PullMode) -> Bool { mode == .pull ? hasShots : hasBrews }

    /// The last shot (Pull) or brew (Brew), unix s.
    func lastUsedAt(in mode: PullMode) -> Int? { mode == .pull ? lastPulledAt : lastBrewedAt }

    static func carousel(_ beans: [WebBean], mode: PullMode = .pull) -> [WebBean] {
        let shown = beans.filter { !$0.frozenNow && $0.archivedAt == nil && $0.fits(mode) }
        let new = shown.filter { !$0.opened(in: mode) }.sorted(by: readier)
        let opened = shown.filter { $0.opened(in: mode) }.sorted(by: readier)
        return new.reversed() + opened
    }

    /// Readier first: ready earlier, undated last.
    private static func readier(_ a: WebBean, _ b: WebBean) -> Bool {
        switch (a.daysToReady, b.daysToReady) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        switch (a.roastDate, b.roastDate) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        if (a.createdAt ?? 0) != (b.createdAt ?? 0) { return (a.createdAt ?? 0) < (b.createdAt ?? 0) }
        return (a.name.lowercased(), a.id) < (b.name.lowercased(), b.id)
    }

    /// The card shown when nothing newer was picked: the bag used last in
    /// this mode, else the readiest new bag (the one in the middle), else the first.
    static func carouselStart(_ ordered: [WebBean], mode: PullMode = .pull) -> Int {
        if let used = lastUsed(ordered, mode: mode) { return used }
        return ordered.lastIndex { !$0.opened(in: mode) } ?? 0
    }

    static func lastPulled(_ beans: [WebBean]) -> Int? { lastUsed(beans, mode: .pull) }

    static func lastUsed(_ beans: [WebBean], mode: PullMode) -> Int? {
        beans.indices.filter { beans[$0].lastUsedAt(in: mode) != nil }
            .max { beans[$0].lastUsedAt(in: mode)! < beans[$1].lastUsedAt(in: mode)! }
    }

    /// Days until the window opens: 0 today, negative once it has (−3: ready
    /// three days ago). Freezer days don't count. Nil without a roast date
    /// or a window.
    var daysToReady: Int? {
        guard let window = restDays, window.count == 2, let roast = Self.day(roastDate),
              let off = Calendar.current.dateComponents([.day], from: roast, to: Self.today).day else { return nil }
        return window[0] - (off >= 0 ? max(0, off - frozenDays) : off)
    }
}

/// Bag details, as Pull Web's bean page shows them.
extension WebBean {
    /// The line under the name: the server's `origin` (the bag's own line,
    /// else country and process); worked out here too when it's empty, so a
    /// bean edited offline or cached by an older build still reads the same.
    var originLine: String {
        let line = origin?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return line.isEmpty ? Self.originFallback(country: country, processing: processing) : line
    }

    /// "Ethiopia, natural": country and process joined, either may be missing.
    static func originFallback(country: String?, processing: String?) -> String {
        [country, processing].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The bag's own line as stored ("" when it follows country and process).
    /// An older server has no `origin_own`; its `origin` is the stored line.
    var ownOriginLine: String { originOwn ?? origin ?? "" }

    var flavours: [String] { (aromatics ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    var isDecaf: Bool { decaffeinated ?? false }
    /// The Beans list's New bag pill: no espresso shots and no filter brews
    /// yet, and not finished (Pull Web, 18 Dec 2026). Only a known
    /// `shots == 0` counts; an older hub without `brews` reads as no brews
    /// unless it sent a last brew.
    var isNewBag: Bool { shots == 0 && !hasBrews && archivedAt == nil }
    var hasShots: Bool { shots.map { $0 > 0 } ?? (lastPulledAt != nil) }
    /// Used at all: a shot or a brew.
    var isOpened: Bool { hasShots || hasBrews }

    /// The Beans list's number on the right: whole grams left in the bag
    /// ("163 g"), nil without a bag size and for a finished bag.
    var gramsLeftLabel: String? {
        guard archivedAt == nil, let gramsLeft else { return nil }
        return "\(max(0, Int(gramsLeft.rounded(.down)))) g"
    }

    /// How full the bag is, 0…1 (grams left over the bag size), for the
    /// Beans list's fill bar; nil wherever there's no grams label or no
    /// bag size.
    var bagFill: Double? {
        guard gramsLeftLabel != nil, let gramsLeft, let bagG, bagG > 0 else { return nil }
        return min(1, max(0, gramsLeft / Double(bagG)))
    }

    /// Nearly empty (15 % or less left): the number and the bar go amber.
    var bagIsLow: Bool { bagFill.map { $0 <= 0.15 } ?? false }

    /// A finished bag's line in the Beans list, what it made (Pull Web's
    /// list): "Finished · 12 shots · 3 brews", "Finished · 1 shot", plain
    /// "Finished" with neither; nil for an open bag.
    var finishedLine: String? {
        guard archivedAt != nil else { return nil }
        let count = { (n: Int?, one: String) -> String? in
            guard let n, n > 0 else { return nil }
            return n == 1 ? "1 \(one)" : "\(n) \(one)s"
        }
        return (["Finished", count(shots, "shot"), count(brews, "brew")].compactMap { $0 }).joined(separator: " · ")
    }

    /// "New bag", "Archived", with "Decaf" after it: one tag, or nil.
    var tag: String? {
        let status = archivedAt != nil ? "Archived" : isOpened ? nil : "New bag"
        let parts = [status, isDecaf ? "Decaf" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static let roastingTypes: [(value: String, label: String)] = [
        ("espresso", "Espresso"), ("filter", "Filter"), ("omni", "Omni"),
    ]

    var roastingTypeLabel: String? {
        Self.roastingTypes.first { $0.value == roastingType }?.label
    }

    /// The Origin card's rows, in Pull Web's order, only the set ones.
    var originDetails: [(label: String, value: String)] {
        [("Country", country), ("Region", region), ("Farm", farm), ("Producer", farmer),
         ("Variety", variety), ("Process", processing), ("Elevation", elevation)]
            .compactMap { label, value in
                guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
                return (label, value)
            }
    }

    /// "€23.90".
    var priceLabel: String? { price.map(Self.priceText).map { "€" + $0 } }
    /// "86 points", "86.5 points".
    var cupScoreLabel: String? { cupScore.map { Self.scoreText($0) + " points" } }

    static func priceText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).grouping(.never))
    }

    /// One decimal, none for a whole score: 86.0 → "86".
    static func scoreText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }
}

/// The editor's bag details and flavour profile (Add and Edit bean), as
/// strings the form binds to; `fields(changedFrom:)` makes the POST/PATCH
/// body for the ones that changed, checked against Pull Web's limits.
struct WebBeanDetailsDraft: Equatable {
    static let maxNotes = 12
    static let maxNoteLength = 40
    static let textLimit = 80

    var aromatics: [String] = []
    /// Typed in the flavour field but not yet a chip; saved as one.
    var pendingNote = ""
    var country = "", region = "", farm = "", farmer = "", variety = "", processing = "", elevation = ""
    var originOwn = ""
    var roastingType = ""
    var decaffeinated = false
    var rating: Int?
    var price = ""
    var cupScore = ""

    init(_ bean: WebBean? = nil) {
        guard let bean else { return }
        aromatics = bean.flavours
        country = bean.country ?? ""
        region = bean.region ?? ""
        farm = bean.farm ?? ""
        farmer = bean.farmer ?? ""
        variety = bean.variety ?? ""
        processing = bean.processing ?? ""
        elevation = bean.elevation ?? ""
        originOwn = bean.ownOriginLine
        roastingType = bean.roastingType ?? ""
        decaffeinated = bean.isDecaf
        rating = bean.rating.flatMap { (1...5).contains($0) ? $0 : nil }
        price = bean.price.map(WebBean.priceText) ?? ""
        cupScore = bean.cupScore.map(WebBean.scoreText) ?? ""
    }

    /// The origin line's placeholder: what it reads as left empty.
    var originPlaceholder: String {
        WebBean.originFallback(country: country, processing: processing)
    }

    /// The chips plus whatever is still typed.
    var allNotes: [String] { Self.adding(Self.split(pendingNote), to: aromatics) }

    /// Typing in the flavour field: each comma commits the note before it as
    /// a chip; the text after the last comma stays in the field. Return
    /// (`submit`) commits the rest too.
    mutating func typeNote(_ text: String, submit: Bool = false) {
        var pieces = text.components(separatedBy: ",")
        let rest = submit ? "" : pieces.removeLast()
        aromatics = Self.adding(pieces.flatMap(Self.split), to: aromatics)
        pendingNote = submit ? "" : rest
    }

    mutating func removeNote(_ note: String) {
        aromatics.removeAll { $0 == note }
    }

    /// Notes from text with commas: trimmed, spaces collapsed, empties dropped.
    static func split(_ text: String) -> [String] {
        text.components(separatedBy: ",").map(normalize).filter { !$0.isEmpty }
    }

    static func normalize(_ note: String) -> String {
        note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Appends the notes that aren't there yet (case ignored), as the server does.
    static func adding(_ notes: [String], to list: [String]) -> [String] {
        var result = list
        for note in notes where !result.contains(where: { $0.caseInsensitiveCompare(note) == .orderedSame }) {
            result.append(note)
        }
        return result
    }

    func fields(changedFrom previous: Self) throws -> [String: Any] {
        var fields: [String: Any] = [:]
        let notes = allNotes
        if notes != previous.allNotes {
            guard notes.count <= Self.maxNotes else {
                throw WebBeanInputError("Keep the flavour profile to \(Self.maxNotes) notes.")
            }
            if let long = notes.first(where: { $0.count > Self.maxNoteLength }) {
                throw WebBeanInputError("“\(long.prefix(20))…” is too long: a flavour note fits \(Self.maxNoteLength) characters.")
            }
            fields["aromatics"] = notes
        }
        let texts: [(key: String, label: String, value: String, old: String, limit: Int)] = [
            ("country", "Country", country, previous.country, Self.textLimit),
            ("region", "Region", region, previous.region, Self.textLimit),
            ("farm", "Farm", farm, previous.farm, Self.textLimit),
            ("farmer", "Producer", farmer, previous.farmer, 120),
            ("variety", "Variety", variety, previous.variety, Self.textLimit),
            ("processing", "Process", processing, previous.processing, Self.textLimit),
            ("elevation", "Elevation", elevation, previous.elevation, 40),
            // "" makes the line follow country and process again.
            ("origin", "Origin line", originOwn, previous.originOwn, Self.textLimit),
        ]
        for text in texts where text.value.trimmed != text.old.trimmed {
            let value = text.value.trimmed
            guard value.count <= text.limit else {
                throw WebBeanInputError("\(text.label) fits \(text.limit) characters.")
            }
            fields[text.key] = value
        }
        if roastingType != previous.roastingType {
            fields["roasting_type"] = roastingType.isEmpty ? NSNull() : roastingType as Any
        }
        if decaffeinated != previous.decaffeinated { fields["decaffeinated"] = decaffeinated }
        if rating != previous.rating {
            if let rating, !(1...5).contains(rating) { throw WebBeanInputError("Rate the bag from 1 to 5.") }
            fields["rating"] = rating as Any? ?? NSNull()
        }
        if let value = try Self.number(price, was: previous.price, places: 2, range: 0...100_000,
                                       problem: "Enter the price in euros, with at most two decimal places.") {
            fields["price"] = value
        }
        if let value = try Self.number(cupScore, was: previous.cupScore, places: 1, range: 0...100,
                                       problem: "Enter a cup score from 0 to 100, with at most one decimal place.") {
            fields["cup_score"] = value
        }
        return fields
    }

    /// nil when unchanged, NSNull when cleared, else the number.
    private static func number(_ text: String, was old: String, places: Int, range: ClosedRange<Double>,
                               problem: String) throws -> Any? {
        guard text.trimmed != old.trimmed else { return nil }
        if text.trimmed.isEmpty { return NSNull() }
        guard let value = decimal(text, places: places, range: range) else { throw WebBeanInputError(problem) }
        return value
    }

    /// "23.9", "23,90" (the locale's separator too) → 23.9; nil for anything
    /// else, more decimals than `places`, or outside `range`.
    static func decimal(_ input: String, places: Int, range: ClosedRange<Double>) -> Double? {
        var text = input.trimmed
        if let separator = Locale.current.decimalSeparator, separator != "." {
            text = text.replacingOccurrences(of: separator, with: ".")
        }
        text = text.replacingOccurrences(of: ",", with: ".")
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !text.isEmpty, pieces.count <= 2,
              pieces.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              pieces.contains(where: { !$0.isEmpty }),
              pieces.count < 2 || pieces[1].count <= places,
              let value = Double(text), range.contains(value) else { return nil }
        return value
    }
}

struct WebBeanInputError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
