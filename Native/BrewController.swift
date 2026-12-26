import Foundation
import Observation
#if os(watchOS)
import WatchKit
#else
import CoreHaptics
import UIKit
#endif

/// Brews this device recorded, waiting for `POST /brews` (OwnedBrewQueue
/// on disk, its own directory so queued shots keep decoding).
@MainActor
@Observable
final class OwnedBrewOutbox {
    enum Status: Equatable {
        case queued(retryNeeded: Bool)
        case saved(withoutCurve: Bool)
    }

    struct UploadReceipt: Equatable {
        let id = UUID()
        let origin: URL
        let deviceID: String
    }

    private let queue: OwnedBrewQueue?
    private var latest: (id: String, status: Status)?
    private var flushing = false
    private(set) var lastUpload: UploadReceipt?

    init(queue: OwnedBrewQueue? = try? .standard()) {
        self.queue = queue
    }

    func status(for id: String) -> Status? {
        latest?.id == id ? latest?.status : nil
    }

    /// Brews from this device still waiting to go up.
    func queued(_ credential: PullWebCredential) -> [OwnedBrew] {
        ((try? queue?.entries(origin: credential.origin, deviceID: credential.deviceID)) ?? []).map(\.brew)
    }

    func enqueue(_ brew: OwnedBrew, credential: PullWebCredential) throws {
        guard let queue else { throw CocoaError(.fileWriteUnknown) }
        try queue.save(.init(origin: credential.origin, deviceID: credential.deviceID, brew: brew))
        latest = (brew.id, .queued(retryNeeded: false))
    }

    func flush(_ credential: PullWebCredential) async {
        guard !flushing, let queue else { return }
        flushing = true
        defer { flushing = false }
        do {
            for entry in try queue.entries(origin: credential.origin, deviceID: credential.deviceID) {
                do {
                    let withoutCurve = try await PullWebAPI.uploadOwnedBrew(entry.brew, credential: credential)
                    if latest?.id == entry.brew.id { latest?.status = .saved(withoutCurve: withoutCurve) }
                } catch PullWebError.status(409) {
                    // The id belongs to a shot: it can never go up. Drop it
                    // rather than block the queue (ids are random; this is a bug).
                } catch PullWebError.status(400) where entry.brew.kettleId != nil {
                    // The kettle was deleted meanwhile: the brew goes up without it.
                    var brew = entry.brew
                    brew.kettleId = nil
                    let withoutCurve = try await PullWebAPI.uploadOwnedBrew(brew, credential: credential)
                    if latest?.id == entry.brew.id { latest?.status = .saved(withoutCurve: withoutCurve) }
                }
                try queue.remove(entry.brew.id)
                lastUpload = UploadReceipt(origin: credential.origin, deviceID: credential.deviceID)
            }
        } catch {
            if !Task.isCancelled, let latest, case .queued = latest.status {
                self.latest?.status = .queued(retryNeeded: true)
            }
        }
    }
}

/// What the next brew starts from: the brewer, grind, prep and recipe from
/// `/brews/defaults`, the coffee and water from the recipe or this brewer's
/// own targets, the temperature from the bag's brews (BrewTargets,
/// BrewBag), then whatever was changed on the ready screen.
struct BrewSetup: Equatable {
    var brewerID: String?
    var method: String?
    var doseDg: Int?
    var waterDg: Int?
    var grinderID: String?
    var grind: String?
    var waterTempC: Double?
    var recipeID: String?
    var recipeText: String?
    /// The kettle that heats the water; nil: no kettle.
    var kettleID: String?
    var prep: [WebPrepStep] = []

    init() {}

    /// Only what the person chose last time: the carry-over's dose, water
    /// and temperature are a past brew's and never become targets.
    init(_ defaults: WebBrewDefaults) {
        brewerID = defaults.brewerId
        method = defaults.method
        grinderID = defaults.grinderId
        grind = defaults.grind
        recipeID = defaults.recipeId
        recipeText = defaults.recipeText
        kettleID = defaults.kettleId
        prep = defaults.prep ?? []
    }

    var ratio: Double? { brewRatio(waterDg: waterDg, doseDg: doseDg) }

    var targets: BrewTargets {
        get { BrewTargets(doseDg: doseDg, waterDg: waterDg, waterTempC: waterTempC) }
        set {
            doseDg = newValue.doseDg
            waterDg = newValue.waterDg
            waterTempC = newValue.waterTempC
        }
    }
}

/// Brew mode on the iPhone, iPad and watch: the scale link, the run, the
/// next brew's setup, the done screen's record and its upload.
@MainActor
@Observable
final class BrewController {
    enum Screen: Equatable { case ready, armed, running, done }

    let scale = ScaleSession()
    let outbox = OwnedBrewOutbox()
    /// The chosen smart kettle, live (BrewKettle).
    let kettle = BrewKettle()

    private(set) var run: BrewRun?
    /// The record the done screen shows, saved in the outbox.
    private(set) var finished: OwnedBrew?
    private(set) var finishedBeanName: String?
    /// The scale was on and saw no pour: the done screen asks to keep or
    /// discard the record instead of saving it.
    private(set) var finishedUnpoured = false
    /// The scale restarted mid-brew; its weight was carried over.
    private(set) var finishedScaleRestarted = false
    private(set) var storageFailed = false
    /// "Pour to start" ran out, or the scale went away while armed.
    private(set) var message: String?

    var setup = BrewSetup()
    /// The brewer picked on the ready screen: sent with `/brews/defaults`.
    private(set) var pinnedBrewerID: String? = UserDefaults.standard.string(forKey: "brewPinnedBrewer")
    var startOnPour = UserDefaults.standard.bool(forKey: "brewStartOnPour") {
        didSet { UserDefaults.standard.set(startOnPour, forKey: "brewStartOnPour") }
    }

    private(set) var brewers: [WebBrewer] = []
    private(set) var recipes: [WebRecipe] = []
    private(set) var prepTools: [WebPrepTool] = []
    private(set) var kettles: [WebKettle] = []
    private(set) var defaultsFor: DefaultsKey?
    private(set) var serverFailed = false
    /// The targets last set from the recipe or the brewer's own: lists that
    /// arrive later may set them again while nobody changed them.
    private var appliedTargets: BrewTargets?

    /// The last brew like the next one (the same bag, brewer and recipe), its
    /// time, for the done screen's difference; loaded on the ready screen.
    private(set) var previous: (key: ComparisonKey, durationDs: Int?)?
    /// The previous brew's time for the brew on screen, taken at its start.
    private(set) var finishedPreviousDs: Int?
    private var runPreviousDs: Int?
    /// The brew just finished, until the server lists it.
    private var lastFinished: (credential: PullWebCredential, comparable: BrewComparable)?
    /// The same brew, for the next brew's temperature (BrewBag).
    private var lastFinishedTemp: BrewTempSource?
    /// The bag on screen, for the temperature (set as its carry-over loads).
    private var bagKey: (credential: PullWebCredential, beanID: String?)?
    /// The bag's brews from the server's last list, and this device's brews
    /// that were still in the outbox when it was asked for.
    private var bagServer: (credential: PullWebCredential, beanID: String, brews: [BrewTempSource],
                            outbox: [BrewTempSource])?
    /// The last `GET /brews?mode=brew&bean_id` list: one list serves the time
    /// comparison and the temperature, read again after a minute, a brew or
    /// another bag.
    private var bagFetch: (credential: PullWebCredential, beanID: String, generation: Int, at: Date,
                           list: [PullWebAPI.BrewTime])?
    /// Heating the smart kettle was started from this screen: a late list
    /// or a refresh for the same setup leaves the temperature as it is
    /// (BrewHeatHold says until when).
    private var heatHold = BrewHeatHold()
    private var heatTimeout: Task<Void, Never>?
    private var heatStartedHere: Bool { heatHold.holds(kettleID: smartKettle?.id) }

    /// The bean and the credential of the brew being run.
    private var runBean: (id: String, name: String)?
    private var runCredential: PullWebCredential?
    private var runSetup = BrewSetup()
    /// The temperature set in Next brew for the run (`runSetup` holds what it records).
    private var runWaterSet: Double?
    /// The scale was connected when the brew started: the water is what it
    /// measured, never the target.
    private(set) var runUsesScale = false
    /// The scale's own button started the brew: its timer is the clock.
    private var runStartedByScale = false
    /// The scale connection the run's readings came from, to notice a reconnect.
    private var runConnection: Date?
    private var lastCue: Int?
    private var ownTimerCommandUntil: Date?
    private var ticker: Task<Void, Never>?
    #if os(iOS)
    var liveActivity: PullLiveActivity?
    /// When the watch was last told the weight (at most once a second).
    private var mirroredAt = Date.distantPast
    private var mirroredLost = false
    #else
    private let runtime = BrewRuntime()
    #endif

    struct DefaultsKey: Equatable {
        let credential: PullWebCredential
        let beanID: String?
        let brewerID: String?
    }

    struct ComparisonKey: Equatable {
        let credential: PullWebCredential
        let beanID: String?
        let brewerID: String?
        let recipeID: String?
        /// Bumped by each finished brew, so the next one compares with it.
        let generation: Int
    }

    private(set) var comparisonGeneration = 0

    init() {
        scale.onReading = { [weak self] reading, date in self?.receive(reading, at: date) }
        scale.onTimer = { [weak self] change, date in self?.scaleTimer(change, at: date) }
    }

    var screen: Screen {
        guard let run else { return finished == nil ? .ready : .done }
        switch run.phase {
        case .armed: return .armed
        case .running: return .running
        case .stopped: return .done
        }
    }

    /// Something runs: the mode switch hides and the bag can't change.
    var busy: Bool { screen != .ready }

    var cues: [BrewCue] {
        let text = (run == nil ? setup : runSetup).recipeText ?? ""
        return BrewCue.parse(text)
    }

    /// The water the recipe was written for, to scale its cues.
    var recipeWaterG: Double? {
        let id = (run == nil ? setup : runSetup).recipeID
        return recipes.first { $0.id == id }?.waterDg.map { Double($0) / 10 }
    }

    var waterTargetG: Double? { (run == nil ? setup : runSetup).waterDg.map { Double($0) / 10 } }

    var currentCue: Int? {
        guard let run, run.phase == .running else { return nil }
        return BrewCue.current(cues, elapsed: run.elapsed(at: .now))
    }

    func cueText(_ index: Int) -> String {
        cues[index].display(recipeWaterG: recipeWaterG, waterG: waterTargetG)
    }

    /// The brewers and recipes the pickers list, after "None" where there
    /// is one: the same on the watch, iPhone and iPad (`brewChoices`).
    var brewerChoices: [WebBrewer] {
        brewChoices(brewers, selected: setup.brewerID, id: \.id, archived: { $0.archivedAt != nil })
    }

    /// Only the recipes for the brewer's method (`brewRecipeFits`); none
    /// fitting leaves just "No recipe".
    var recipeChoices: [WebRecipe] {
        let method = nextMethod
        return brewChoices(recipes.filter { brewRecipeFits($0.method, method: method) },
                           selected: setup.recipeID, id: \.id, archived: { $0.archivedAt != nil })
    }

    /// The next brew's method: the brewer's, else the carried-over one.
    private var nextMethod: String? { brewers.first { $0.id == setup.brewerID }?.method ?? setup.method }

    /// Drops a recipe written for another method than the brewer's (after a
    /// brewer change, or a carry-over from before recipes were filtered).
    /// True when it did; the caller sets the targets again so the recipe's
    /// dose and water don't stay.
    @discardableResult
    private func dropMismatchedRecipe() -> Bool {
        guard !busy, let id = setup.recipeID, let recipe = recipes.first(where: { $0.id == id }),
              !brewRecipeFits(recipe.method, method: nextMethod) else { return false }
        setup.recipeID = nil
        setup.recipeText = nil
        return true
    }

    var brewer: WebBrewer? { brewers.first { $0.id == setup.brewerID } }
    var recipe: WebRecipe? { recipes.first { $0.id == setup.recipeID } }

    // MARK: Kettle

    /// The kettles the Kettle row lists after "No kettle"; none: no row.
    var kettleChoices: [WebKettle] {
        brewChoices(kettles, selected: setup.kettleID, id: \.id, archived: { $0.archivedAt != nil })
    }

    /// The chosen kettle, while it is still on the server.
    var chosenKettle: WebKettle? { kettles.first { $0.id == setup.kettleID } }

    /// The chosen kettle when it is a smart one: the ready screen shows it live.
    var smartKettle: WebKettle? { chosenKettle.flatMap { $0.isSmart && $0.archivedAt == nil ? $0 : nil } }

    private static let kettlePickKey = "brewPickedKettle"
    private static let kettleBaseKey = "brewPickedKettleBase"
    private static let noKettle = "none"

    /// The Kettle row: remembered over the carry-over (`/brews/defaults`)
    /// until the server's own choice moves on (`applyKettlePick`).
    func pickKettle(_ kettle: WebKettle?, credential: PullWebCredential?) {
        guard !busy else { return }
        let defaults = UserDefaults.standard
        defaults.set(kettle?.id ?? Self.noKettle, forKey: Self.kettlePickKey)
        defaults.set(serverKettleID ?? Self.noKettle, forKey: Self.kettleBaseKey)
        setup.kettleID = kettle?.id
        // Another kettle: the one heated for the screen holds nothing now.
        endHeat()
        // The temperature goes with it: a smart kettle takes what's set.
        if let credential { sendKettleTarget(credential, after: .zero) }
    }

    /// The carry-over's kettle, before the person's pick.
    private var serverKettleID: String?

    /// A pick made over the carry-over stays while the carry-over is what
    /// it was then; once it shows the pick (a brew with it) or something
    /// else (a brew elsewhere), the server's choice counts again.
    private func applyKettlePick(server: String?) {
        serverKettleID = server
        let defaults = UserDefaults.standard
        guard let pick = defaults.string(forKey: Self.kettlePickKey) else { return }
        let base = defaults.string(forKey: Self.kettleBaseKey)
        if base == (server ?? Self.noKettle) {
            setup.kettleID = pick == Self.noKettle ? nil : pick
        } else {
            defaults.removeObject(forKey: Self.kettlePickKey)
            defaults.removeObject(forKey: Self.kettleBaseKey)
        }
    }

    /// What Heat heats to: the temperature on screen (KettleText.heatTarget).
    var heatTarget: Double? {
        KettleText.heatTarget(screen: setup.waterTempC, kettle: kettle.status(for: smartKettle?.id)).celsius
    }

    /// What a tap on the kettle offers: Heat to the screen's temperature
    /// (else the kettle's own target) when it's off,
    /// Switch off while it heats or holds; nothing offline, off the base,
    /// before a reading, or while a switch is on its way.
    var kettleAction: (title: String, on: Bool)? {
        guard let kettle = smartKettle, let status = self.kettle.status(for: kettle.id),
              !self.kettle.switching else { return nil }
        switch status.state {
        case "offline", "lifted": return nil
        case "heating", "ready": return ("Switch off", false)
        default:
            return (heatTarget.map { "Heat to \(KettleText.degrees($0))" } ?? "Heat", true)
        }
    }

    /// Heat or Switch off: only ever from a person's tap (and a confirmation).
    func powerKettle(on: Bool, credential: PullWebCredential?) {
        guard let credential, let kettle = smartKettle, screen == .ready else { return }
        if on {
            Task { await heatKettle(credential) }
            return
        }
        endHeat()
        Task { await self.kettle.power(credential, id: kettle.id, on: false) }
    }

    /// Heat from this screen (the hold, the double tap, Heat to …): to the
    /// temperature on screen, sent first when the kettle has another target.
    /// False when it didn't go (the kettle's error says why).
    @discardableResult
    func heatKettle(_ credential: PullWebCredential) async -> Bool {
        guard let kettle = smartKettle, screen == .ready, !busy else { return false }
        let plan = KettleText.heatTarget(screen: setup.waterTempC, kettle: self.kettle.status(for: kettle.id))
        heatStarted()
        // Another bag's or brewer's carry-over still on its way: the
        // temperature it brings goes to the kettle once it's on screen.
        if setupLoading { heatHold.setupChanged() }
        let went = await self.kettle.heat(credential, id: kettle.id, target: plan.send)
        if !went { heatFailed(kettleID: kettle.id) }
        return went
    }

    /// The person changed the temperature (or picked a recipe or kettle):
    /// the smart kettle takes it as its target, a moment after the last
    /// change. Never from a reload: only the person's own changes send.
    func sendKettleTarget(_ credential: PullWebCredential, after delay: Duration = .milliseconds(700)) {
        guard !busy, let kettle = smartKettle, let celsius = setup.waterTempC,
              KettleText.targetRange.contains(celsius) else { return }
        self.kettle.sendTarget(credential, id: kettle.id, celsius: celsius, after: delay)
    }

    // MARK: Server

    func loadLists(_ credential: PullWebCredential) async {
        async let brewers = try? PullWebAPI.brewers(credential)
        async let recipes = try? PullWebAPI.recipes(credential)
        async let tools = try? PullWebAPI.prepTools(credential)
        async let kettles = try? PullWebAPI.kettles(credential)
        let (b, r, t, k) = await (brewers, recipes, tools, kettles)
        if let b { self.brewers = b }
        if let r { self.recipes = r }
        if let t { self.prepTools = t }
        if let k { self.kettles = k }
        serverFailed = b == nil && r == nil
        let dropped = dropMismatchedRecipe()
        // The recipe's numbers, when the defaults came before the recipes
        // (or no recipe's, when it was for another method).
        if r != nil || dropped, !busy, defaultsFor != nil, setup.targets == appliedTargets { applyTargets() }
    }

    /// Coffee and water from the recipe, else the brewer's own targets; the
    /// temperature from the bag's brews as BrewTargets says. Once heating
    /// was started from this screen the temperature stays, unless the person
    /// picked a recipe (`byHand`).
    private func applyTargets(byHand: Bool = false) {
        var next = targetsNow()
        if heatStartedHere, !byHand, setup.waterTempC != nil { next.waterTempC = setup.waterTempC }
        setup.targets = next
        appliedTargets = next
    }

    private func targetsNow() -> BrewTargets {
        let recipe = recipes.first { $0.id == setup.recipeID }
            .map { BrewTargets(doseDg: $0.doseDg, waterDg: $0.waterDg, waterTempC: $0.waterTempC) }
        return BrewTargets.next(recipe: recipe, own: Self.ownTargets(brewerID: setup.brewerID),
                                recipeID: setup.recipeID, method: setup.method, bag: bag())
    }

    /// The bag on screen and its brews: the server's last list (else what
    /// this device kept from an earlier one), the outbox, the brew just
    /// finished. Nil without a bag.
    private func bag() -> BrewBag? {
        guard let bagKey, let beanID = bagKey.beanID else { return nil }
        let credential = bagKey.credential
        let fetched = bagServer.flatMap { $0.credential == credential && $0.beanID == beanID ? $0 : nil }
        let queued = outbox.queued(credential).filter { $0.beanId == beanID }.map(Self.tempSource)
        let outbox = queued + (fetched?.outbox ?? []).filter { brew in !queued.contains { $0.id == brew.id } }
        let finished = lastFinished?.credential == credential ? lastFinishedTemp : nil
        let brews = BrewBag.merged(server: fetched?.brews, cached: Self.keptBag(credential, beanID: beanID),
                                   outbox: outbox, finished: finished)
        return BrewBag(beanID: beanID, brews: brews, known: Self.setTemperatures)
    }

    /// The bag's list arrived: kept on the device, and the temperature set
    /// again when nobody changed the targets since they were set, nothing
    /// runs, and it's still the bag on screen.
    private func bagListed(_ list: [PullWebAPI.BrewTime], credential: PullWebCredential, beanID: String,
                           outboxThen: [OwnedBrew]) {
        storeBag(list, credential: credential, beanID: beanID, outboxThen: outboxThen)
        guard bagKey?.credential == credential, bagKey?.beanID == beanID, defaultsFor != nil,
              let next = BrewTargets.refreshed(current: setup.targets, applied: appliedTargets, next: targetsNow(),
                                               busy: busy, heatStarted: heatStartedHere) else { return }
        setup.targets = next
        appliedTargets = next
    }

    private func storeBag(_ list: [PullWebAPI.BrewTime], credential: PullWebCredential, beanID: String,
                          outboxThen: [OwnedBrew]) {
        let brews = list.map(Self.tempSource)
        bagServer = (credential, beanID, brews, outboxThen.filter { $0.beanId == beanID }.map(Self.tempSource))
        Self.keepBag(BrewBag.kept(brews), credential: credential, beanID: beanID)
    }

    /// The bag's brews (`GET /brews?mode=brew&bean_id`, every brewer), read
    /// once for the temperature and the time comparison: again after a
    /// minute, a finished brew or another bag. Nil when it fails.
    private func bagList(_ credential: PullWebCredential, beanID: String) async -> [PullWebAPI.BrewTime]? {
        if let bagFetch, bagFetch.credential == credential, bagFetch.beanID == beanID,
           bagFetch.generation == comparisonGeneration, bagFetch.at.timeIntervalSinceNow > -60 {
            return bagFetch.list
        }
        let generation = comparisonGeneration
        guard let fresh = try? await PullWebAPI.brewTimes(credential, beanID: beanID, brewerID: nil, limit: 50)
        else { return nil }
        bagFetch = (credential, beanID, generation, .now, fresh)
        return fresh
    }

    /// The bag or brewer on screen changed and its carry-over isn't applied yet.
    private var setupLoading: Bool {
        guard let bagKey else { return false }
        return defaultsFor != DefaultsKey(credential: bagKey.credential, beanID: bagKey.beanID, brewerID: pinnedBrewerID)
    }

    /// Heat was started from this screen (the hold, or Heat to …). Still
    /// off 15 s later: it didn't go.
    func heatStarted() {
        guard let id = smartKettle?.id else { return }
        heatHold.started(kettleID: id)
        heatTimeout?.cancel()
        heatTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, self.kettle.status(for: id)?.isOn != true else { return }
            self.heatHold.timedOut(kettleID: id)
        }
    }

    /// The heat for this kettle was refused or couldn't be sent.
    func heatFailed(kettleID: String) { heatHold.failed(kettleID: kettleID) }

    /// A reading of the kettle on screen changed on or off: off after it was
    /// on (switched off elsewhere, or its hold ran out) ends the heat.
    func kettleReported(on: Bool?) { heatHold.reported(on: on, kettleID: smartKettle?.id) }

    private func endHeat() {
        heatTimeout?.cancel()
        heatHold.end()
    }

    /// After a new bag or brewer while the kettle heated for the screen: the
    /// temperature now on screen becomes the kettle's target (the person's
    /// change, as a recipe pick), unless it already is, and holds again.
    private func settleHeat(_ credential: PullWebCredential) {
        guard heatHold.settle(kettleID: smartKettle?.id), let kettle = smartKettle,
              let celsius = setup.waterTempC else { return }
        if let target = self.kettle.status(for: kettle.id)?.shownTargetC, abs(target - celsius) < 0.05 { return }
        sendKettleTarget(credential)
    }

    private static func tempSource(_ brew: PullWebAPI.BrewTime) -> BrewTempSource {
        BrewTempSource(id: brew.id, beanID: brew.bean?.id, recipeID: brew.recipe?.id, method: brew.method,
                       at: brew.startedAt ?? brew.createdAt ?? 0, waterTempC: brew.waterTempC)
    }

    private static func tempSource(_ brew: OwnedBrew) -> BrewTempSource {
        BrewTempSource(id: brew.id, beanID: brew.beanId, recipeID: brew.recipeId, method: brew.method,
                       at: Double(brew.startedAt), waterTempC: brew.waterTempC)
    }

    private static let setTemperaturesKey = "brewWaterSetByBrew"
    private static let keptBagsKey = "brewBagTemperatures"

    /// What this device set for its brews that recorded the kettle's reading.
    static var setTemperatures: BrewSetTemperatures {
        get {
            UserDefaults.standard.data(forKey: setTemperaturesKey)
                .flatMap { try? JSONDecoder().decode(BrewSetTemperatures.self, from: $0) } ?? BrewSetTemperatures()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: setTemperaturesKey) }
    }

    private struct KeptBag: Codable {
        let at: Double
        let brews: [BrewTempSource]
    }

    private static func keptBagKey(_ credential: PullWebCredential, beanID: String) -> String {
        "\(credential.origin.absoluteString)|\(beanID)"
    }

    private static func keptBags() -> [String: KeptBag] {
        UserDefaults.standard.data(forKey: keptBagsKey)
            .flatMap { try? JSONDecoder().decode([String: KeptBag].self, from: $0) } ?? [:]
    }

    /// What an earlier list said about this bag, until the server answers.
    private static func keptBag(_ credential: PullWebCredential, beanID: String) -> [BrewTempSource] {
        keptBags()[keptBagKey(credential, beanID: beanID)]?.brews ?? []
    }

    /// The 16 bags last listed, each with only what the rules read.
    private static func keepBag(_ brews: [BrewTempSource], credential: PullWebCredential, beanID: String) {
        var bags = keptBags()
        bags[keptBagKey(credential, beanID: beanID)] = KeptBag(at: Date.now.timeIntervalSince1970, brews: brews)
        if bags.count > 16 {
            for key in bags.sorted(by: { $0.value.at < $1.value.at }).prefix(bags.count - 16).map(\.key) {
                bags[key] = nil
            }
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(bags), forKey: keptBagsKey)
    }

    /// The carry-over for the bag on screen (and the pinned brewer).
    func loadDefaults(_ credential: PullWebCredential, beanID: String?) async {
        let key = DefaultsKey(credential: credential, beanID: beanID, brewerID: pinnedBrewerID)
        guard !busy else { return }
        // The temperature follows this bag from now on (what's known of it at
        // once); another bag is the person's change, as another brewer is.
        if bagKey?.credential != credential || bagKey?.beanID != beanID {
            if bagKey != nil { heatHold.setupChanged() }
            bagKey = (credential, beanID)
            // Back to the bag whose carry-over is on screen (the other one's
            // never came): its temperature again, unless changed by hand.
            if key == defaultsFor, setup.targets == appliedTargets { applyTargets() }
        }
        guard key != defaultsFor else {
            settleHeat(credential)
            return
        }
        // A bag this device knows nothing of yet: its list is asked for with
        // the carry-over, so the temperature doesn't show the recipe's first
        // and then jump (waited for at most 1.5 s).
        let queuedThen = outbox.queued(credential)
        let listing: Task<[PullWebAPI.BrewTime]?, Never>? = beanID.flatMap { id in
            bagServer?.credential == credential && bagServer?.beanID == id ? nil
                : Task { await self.bagList(credential, beanID: id) }
        }
        // The targets never come from the server: show them now, not after
        // its reply (or its 15 s timeout while the hub can't be reached).
        if setup.waterDg == nil || setup.doseDg == nil { applyTargets() }
        do {
            let defaults = try await PullWebAPI.brewDefaults(credential, beanID: beanID, brewerID: pinnedBrewerID)
            guard !busy, !Task.isCancelled else { return }
            var late: Task<[PullWebAPI.BrewTime]?, Never>?
            if let listing, let beanID {
                if let list = await value(of: listing, within: .milliseconds(1500)) {
                    if !busy, !Task.isCancelled {
                        storeBag(list, credential: credential, beanID: beanID, outboxThen: queuedThen)
                    }
                } else {
                    late = listing
                }
            }
            guard !busy, !Task.isCancelled else { return }
            setup = BrewSetup(defaults)
            applyKettlePick(server: defaults.kettleId)
            dropMismatchedRecipe()
            applyTargets()
            defaultsFor = key
            serverFailed = false
            // Later than 1.5 s: the list still counts when it comes, as any
            // list does (bagListed: not over a hand change, a brew or a heat),
            // and a kettle heating for the screen takes the temperature then.
            if let late, let beanID {
                Task {
                    if let list = await late.value {
                        self.bagListed(list, credential: credential, beanID: beanID, outboxThen: queuedThen)
                    }
                    if self.bagKey?.credential == credential, self.bagKey?.beanID == beanID {
                        self.settleHeat(credential)
                    }
                }
            } else {
                settleHeat(credential)
            }
        } catch {
            if !Task.isCancelled { serverFailed = true }
            if setup.waterDg == nil || setup.doseDg == nil { applyTargets() }
            if !Task.isCancelled { settleHeat(credential) }
        }
    }

    private static func targetKey(_ brewerID: String?) -> String { "brewWaterTarget.\(brewerID ?? "none")" }
    private static func doseKey(_ brewerID: String?) -> String { "brewDoseTarget.\(brewerID ?? "none")" }
    private static func temperatureKey(_ brewerID: String?) -> String { "brewTempTarget.\(brewerID ?? "none")" }

    /// What was set in Next brew for this brewer's last brew without a recipe.
    static func ownTargets(brewerID: String?) -> BrewTargets? {
        let defaults = UserDefaults.standard
        let water = defaults.integer(forKey: targetKey(brewerID))
        let dose = defaults.integer(forKey: doseKey(brewerID))
        let temperature = defaults.double(forKey: temperatureKey(brewerID))
        let own = BrewTargets(doseDg: dose > 0 ? dose : nil, waterDg: water > 0 ? water : nil,
                              waterTempC: temperature > 0 ? temperature : nil)
        return own == BrewTargets() ? nil : own
    }

    private static func saveOwnTargets(_ targets: BrewTargets?, brewerID: String?) {
        guard let targets else { return }
        let defaults = UserDefaults.standard
        if let water = targets.waterDg, water > 0 { defaults.set(water, forKey: targetKey(brewerID)) }
        if let dose = targets.doseDg, dose > 0 { defaults.set(dose, forKey: doseKey(brewerID)) }
        if let temperature = targets.waterTempC, temperature > 0 { defaults.set(temperature, forKey: temperatureKey(brewerID)) }
    }

    // MARK: The last comparable brew

    func comparisonKey(_ credential: PullWebCredential, beanID: String?) -> ComparisonKey {
        ComparisonKey(credential: credential, beanID: beanID, brewerID: setup.brewerID,
                      recipeID: setup.recipeID, generation: comparisonGeneration)
    }

    /// The last brew with this bag, brewer and recipe (`GET /brews?mode=brew&
    /// bean_id`, the brewer and recipe matched here), with this device's
    /// brews still waiting to go up: loaded before the brew, as a shot's
    /// last time on the bag is, so the done screen has it at once. The same
    /// list (every brewer) gives the next brew's temperature (BrewBag).
    func loadPrevious(_ key: ComparisonKey) async {
        guard previous?.key != key else { return }
        guard let beanID = key.beanID else {
            previous = (key, nil)
            return
        }
        // Brews that go up while the list is read are in it, or still here.
        let queuedThen = outbox.queued(key.credential)
        let list = await bagList(key.credential, beanID: beanID)
        guard !Task.isCancelled else { return }
        var candidates: [BrewComparable] = (list ?? []).compactMap { brew in
            guard let duration = brew.durationDs else { return nil }
            return BrewComparable(id: brew.id, beanID: brew.bean?.id, brewerID: brew.brewer?.id,
                                  recipeID: brew.recipe?.id, at: brew.startedAt ?? brew.createdAt ?? 0,
                                  durationDs: duration)
        }
        if let list { bagListed(list, credential: key.credential, beanID: beanID, outboxThen: queuedThen) }
        candidates += outbox.queued(key.credential).map(Self.comparable)
        if let lastFinished, lastFinished.credential == key.credential { candidates.append(lastFinished.comparable) }
        let found = BrewComparable.previous(candidates, beanID: beanID, brewerID: key.brewerID, recipeID: key.recipeID)
        previous = (key, found?.durationDs)
    }

    private static func comparable(_ brew: OwnedBrew) -> BrewComparable {
        BrewComparable(id: brew.id, beanID: brew.beanId, brewerID: brew.brewerId, recipeID: brew.recipeId,
                       at: Double(brew.startedAt), durationDs: brew.durationDs)
    }

    func pinBrewer(_ brewer: WebBrewer, credential: PullWebCredential?, beanID: String?) {
        guard !busy else { return }
        // Another brewer is the person's change: the temperature is worked out again.
        if brewer.id != setup.brewerID { heatHold.setupChanged() }
        pinnedBrewerID = brewer.id
        UserDefaults.standard.set(brewer.id, forKey: "brewPinnedBrewer")
        setup.brewerID = brewer.id
        setup.method = brewer.method
        // A recipe for another method goes, and its dose and water with it.
        if dropMismatchedRecipe() { applyTargets() }
        if let credential { Task { await loadDefaults(credential, beanID: beanID) } }
    }

    func pickRecipe(_ recipe: WebRecipe?, credential: PullWebCredential? = nil) {
        guard !busy else { return }
        setup.recipeID = recipe?.id
        setup.recipeText = recipe?.text
        // A recipe's own dose and water, as written, and its temperature as
        // the bag says; no recipe: the brewer's own targets.
        applyTargets(byHand: true)
        // The recipe's temperature becomes the smart kettle's target.
        if let credential { sendKettleTarget(credential, after: .zero) }
    }

    // MARK: Scale

    /// Keeps the scale connected while the screen is up or a brew runs.
    func maintainScale(active: Bool) async {
        while !Task.isCancelled {
            if active || busy {
                switch scale.state {
                case .idle, .failed: scale.connect()
                default: break
                }
            } else if scale.state != .idle, !busy {
                scale.disconnect()
                return
            }
            do { try await Task.sleep(for: .seconds(active ? 4 : 2)) } catch { break }
        }
        if !busy { scale.disconnect() }
    }

    private func receive(_ reading: ScaleReading, at date: Date) {
        guard var run else { return }
        switch run.phase {
        case .armed:
            switch run.armedReading(grams: reading.grams, at: date) {
            case .waiting:
                self.run = run
            case .retare:
                self.run = run
                scale.send(.tare)
            case let .start(at):
                self.run = run
                sendTimer(.startTimer)
                began(at: at)
            }
        case .running:
            if let since = scale.connectedSince, since != runConnection {
                // Back after a loss: the next reading says whether the scale
                // kept its tare or restarted at zero (BrewRun.reading).
                if runConnection != nil { run.scaleReconnected() }
                runConnection = since
            }
            run.reading(grams: reading.grams, at: date)
            self.run = run
            #if os(iOS)
            liveActivity?.brewSample(weightDecigrams: run.weightDg, step: stepLine)
            if date.timeIntervalSince(mirroredAt) >= 1 { publishMirror(durable: false) }
            #endif
        case .stopped:
            break
        }
    }

    /// The scale's own button: a timer started on the scale starts the brew
    /// (just started, not one already running when we connected), and
    /// stopped on the scale stops it. Our own commands are ignored.
    private func scaleTimer(_ change: ScaleTimerWatch.Change, at date: Date) {
        if let until = ownTimerCommandUntil, date < until { return }
        guard let since = scale.connectedSince, date.timeIntervalSince(since) > 2 else { return }
        switch change {
        case let .started(atMs):
            guard screen == .ready || screen == .armed, atMs < 3000, let context = readyContext else { return }
            if screen == .armed { run = nil }
            start(context, at: date.addingTimeInterval(-Double(atMs) / 1000), tare: false)
            runStartedByScale = true
        case let .stopped(atMs, since):
            guard screen == .running, let startedAt = run?.startedAt else { return }
            // Its own timer ran the brew: the time it shows is the brew's.
            // Otherwise the timer stopped at the first reading that held still.
            let at = runStartedByScale ? startedAt.addingTimeInterval(Double(atMs) / 1000) : since
            stop(sendToScale: false, at: min(max(at, startedAt), .now))
        }
    }

    private func sendTimer(_ command: ScaleCommand) {
        ownTimerCommandUntil = .now.addingTimeInterval(1.5)
        scale.send(command)
    }

    /// A moment after the reset, so the scale takes both commands.
    private func sendAfterReset(_ command: ScaleCommand) {
        ownTimerCommandUntil = .now.addingTimeInterval(1.7)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, self.scale.connected else { return }
            self.ownTimerCommandUntil = .now.addingTimeInterval(1.5)
            self.scale.send(command)
        }
    }

    // MARK: Run

    /// What a start from the scale needs; set by the ready screen.
    struct ReadyContext {
        let credential: PullWebCredential
        let beanID: String?
        let beanName: String?
    }

    var readyContext: ReadyContext?

    /// Hold to brew: starts now (tare and start the scale timer), or arms
    /// "start on first pour" when that is on and a scale is connected.
    func hold(_ context: ReadyContext) {
        guard screen == .ready else { return }
        message = nil
        if startOnPour, scale.connected {
            prepare(context)
            run = .armed(at: .now, intervalDs: scale.intervalDs)
            // The scale's timer back to 0:00, then the tare; it starts with the pour.
            sendTimer(.resetTimer)
            sendAfterReset(.tare)
            beginRuntime()
            startTicker()
        } else {
            start(context, at: .now, tare: true)
        }
    }

    private func prepare(_ context: ReadyContext) {
        runCredential = context.credential
        runBean = context.beanID.map { ($0, context.beanName ?? "") }
        runSetup = setup
        runWaterSet = setup.waterTempC
        // The water as the smart kettle measured it, when that's a brew
        // temperature, else the temperature set.
        runSetup.waterTempC = BrewWater.recorded(measured: kettle.measuredWater(for: smartKettle?.id),
                                                 set: setup.waterTempC)
        runUsesScale = scale.connected
        runStartedByScale = false
        runConnection = scale.connectedSince
        finished = nil
        finishedUnpoured = false
        finishedScaleRestarted = false
        storageFailed = false
        lastCue = nil
        // What was set for a brew without a recipe becomes the brewer's own target.
        Self.saveOwnTargets(BrewTargets.own(after: setup.targets, withRecipe: setup.recipeID != nil,
                                            before: Self.ownTargets(brewerID: setup.brewerID)),
                            brewerID: setup.brewerID)
        // The last brew like this one, if it was loaded for this bag, brewer and recipe.
        if let previous, previous.key.credential == context.credential, previous.key.beanID == context.beanID,
           previous.key.brewerID == setup.brewerID, previous.key.recipeID == setup.recipeID {
            runPreviousDs = previous.durationDs
        } else {
            runPreviousDs = nil
        }
    }

    private func start(_ context: ReadyContext, at date: Date, tare: Bool) {
        prepare(context)
        // From the scale's own button its timer runs already, and the
        // weight is whatever the person tared to.
        let tared = tare && scale.connected
        run = .started(at: date, tared: tared, intervalDs: scale.intervalDs)
        if tared {
            // From 0:00: a timer stopped at the last brew's time would start from there.
            sendTimer(.resetTimer)
            sendAfterReset(.tareAndStart)
        }
        beginRuntime()
        began(at: date)
    }

    private func began(at date: Date) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = true
        liveActivity?.beginBrew(startedAt: min(date, .now), waterTargetGrams: runSetup.waterDg.map { $0 / 10 },
                                brewer: brewers.first { $0.id == runSetup.brewerID }?.name, step: stepLine)
        mirroredLost = false
        publishMirror(durable: true)
        #endif
        BrewHaptics.play(.start)
        startTicker()
    }

    /// Cancels an armed brew (hold again, or the 2-minute limit).
    func disarm(_ reason: String? = nil) {
        guard screen == .armed else { return }
        run = nil
        message = reason
        endRuntime()
    }

    /// Hold to stop: the record goes into the outbox and up.
    func stop(sendToScale: Bool = true, at date: Date = .now) {
        guard var run, run.phase == .running else { return }
        run.stop(at: date)
        self.run = run
        if sendToScale { sendTimer(.stopTimer) }
        ticker?.cancel()
        ticker = nil
        #if os(iOS)
        liveActivity?.end()
        publishMirror(durable: true)
        #endif
        // One cue: the watch's melodic done (its hold no longer plays its
        // own stop), the hub's save sound on the iPhone and iPad.
        BrewHaptics.play(.done)
        #if os(iOS)
        PullFeedback.shared.play("success")
        #endif
        guard let durationDs = run.durationDs, let startedAt = run.startedAt else { return }
        var brew = OwnedBrew(id: newRecordID(), startedAt: Int(startedAt.timeIntervalSince1970), durationDs: durationDs)
        let setup = runSetup
        brew.method = setup.method ?? brewers.first { $0.id == setup.brewerID }?.method ?? BrewMethod.pourover.rawValue
        brew.brewerId = setup.brewerID
        brew.beanId = runBean?.id
        // With a scale, what it measured (nothing when nothing was poured);
        // without one, the water entered for the brew.
        brew.waterDg = runUsesScale ? (run.poured ? run.waterDg : nil) : setup.waterDg
        brew.doseDg = setup.doseDg
        brew.grinderId = setup.grinderID
        brew.grind = setup.grind.flatMap { $0.isEmpty ? nil : $0 }
        brew.waterTempC = setup.waterTempC
        // A kettle deleted since it was picked isn't sent.
        brew.kettleId = setup.kettleID.flatMap { id in kettles.isEmpty || kettles.contains { $0.id == id } ? id : nil }
        // "No kettle" over kettles there are: not the carry-over's.
        brew.noKettle = setup.kettleID == nil && !kettles.isEmpty ? true : nil
        brew.recipeId = setup.recipeID
        brew.recipeText = setup.recipeText.flatMap { $0.isEmpty ? nil : $0 }
        brew.prep = setup.prep.isEmpty ? nil : setup.prep.map { WebPrepStep(toolId: $0.toolId, setting: $0.setting) }
        if !run.samples.isEmpty {
            brew.samples = run.uploadSamples()
            brew.samplesTotal = run.uploadTotal()
        }
        brew.marks = run.marks.isEmpty ? nil : run.marks
        finished = brew
        finishedBeanName = runBean?.name
        finishedPreviousDs = runPreviousDs
        if let credential = runCredential {
            lastFinished = (credential, Self.comparable(brew))
            lastFinishedTemp = Self.tempSource(brew)
        }
        comparisonGeneration += 1
        finishedScaleRestarted = run.scaleRestarted
        finishedUnpoured = runUsesScale && !run.poured
        // A brew the scale saw no pour for waits for Keep or Discard.
        if !finishedUnpoured { save() }
        endRuntime()
    }

    /// Keep a brew the scale saw no pour for.
    func keepUnpoured() {
        guard finishedUnpoured else { return }
        finishedUnpoured = false
        save()
    }

    /// Throw away a brew the scale saw no pour for, back to ready.
    func discardUnpoured() {
        guard finishedUnpoured else { return }
        if lastFinished?.comparable.id == finished?.id {
            lastFinished = nil
            lastFinishedTemp = nil
        }
        finished = nil
        acknowledge()
    }

    /// The scale was on for this brew and is gone now: it reconnects by
    /// itself, the clock keeps going.
    var scaleLost: Bool { screen == .running && runUsesScale && !scale.connected }

    func save() {
        guard let brew = finished, let credential = runCredential else { return }
        do {
            try outbox.enqueue(brew, credential: credential)
            storageFailed = false
            // A reading comes back in the carry-over: as what was set for it.
            BrewWater.remember(recorded: brew.waterTempC, set: runWaterSet)
            // And in the bag's next brew, by this brew's id (BrewSetTemperatures).
            Self.setTemperatures.remember(id: brew.id, recorded: brew.waterTempC, set: runWaterSet)
            Task { await outbox.flush(credential) }
        } catch {
            storageFailed = true
        }
    }

    func mark(_ kind: BrewMark.Kind) {
        guard var run, run.phase == .running else { return }
        run.mark(kind, at: .now)
        self.run = run
        BrewHaptics.play(.tick)
    }

    /// Done: back to ready. Rating and note happen later, on the brew's page.
    func acknowledge() {
        guard screen == .done else { return }
        run = nil
        endHeat()
        finished = nil
        finishedUnpoured = false
        finishedScaleRestarted = false
        storageFailed = false
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
        // The next brew's carry-over includes this one.
        defaultsFor = nil
    }

    var saveStatus: OwnedBrewOutbox.Status? { finished.flatMap { outbox.status(for: $0.id) } }

    /// The running brew's name for a step's alert on the watch: its method
    /// ("Pour over"), else "Brew" as the Live Activity's title.
    private var brewTitle: String {
        BrewMethod.label(runSetup.method ?? brewers.first { $0.id == runSetup.brewerID }?.method) ?? "Brew"
    }

    /// "Bloom to 50 g" while a brew runs, for the Live Activity.
    private var stepLine: String? {
        currentCue.map(cueText)
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
    }

    private func tick() {
        guard let run else { return }
        if run.armedTooLong(at: .now) { disarm("No pour in two minutes") ; return }
        if run.phase == .armed, !scale.connected { disarm("Scale disconnected"); return }
        guard run.phase == .running else { return }
        let cue = currentCue
        if cue != lastCue {
            // The first cue at 0:00 starts with the brew; the start already buzzed.
            let buzzes = cue.map { lastCue != nil || cues[$0].atS > 0 } ?? false
            if buzzes { BrewHaptics.play(.cue) }
            lastCue = cue
            #if os(iOS)
            // The same step buzzes on the watch through the Live Activity, even
            // when Pull isn't open there; the 0:00 step came with the start.
            let alert = buzzes ? cue.flatMap { cue in
                stepLine.map { BrewStepAlert(step: cue, title: brewTitle, body: $0) }
            } : nil
            liveActivity?.brewSample(weightDecigrams: run.weightDg, step: stepLine, force: true, alert: alert)
            publishMirror(durable: true)
            #endif
        }
        #if os(iOS)
        if scaleLost != mirroredLost {
            mirroredLost = scaleLost
            liveActivity?.brewSample(weightDecigrams: run.weightDg,
                                     step: scaleLost ? "Scale lost, reconnecting" : stepLine, force: true)
            publishMirror(durable: true)
        }
        #endif
        if run.elapsed(at: .now) >= Double(BrewRun.maximumDs) / 10 { stop() }
    }

    #if os(iOS)
    /// The running brew for the watch (BrewMirror); `ended` once stopped.
    private func publishMirror(durable: Bool) {
        guard let run, let startedAt = run.startedAt else { return }
        mirroredAt = .now
        let cues = cues
        let current = run.phase == .running ? BrewCue.current(cues, elapsed: run.elapsed(at: .now)) : nil
        let next = current.map { $0 + 1 } ?? 0
        let mirror = BrewMirror(
            phase: run.phase == .running ? .running : .ended, startedAt: startedAt, sentAt: .now,
            weightDg: run.weightDg, targetDg: runSetup.waterDg, doseDg: runSetup.doseDg,
            step: current.map(cueText),
            next: cues.indices.contains(next) && run.phase == .running
                ? "\(brewClock(cues[next].atS * 10)) \(cueText(next))" : nil,
            bean: runBean?.name, scaleLost: scaleLost, scale: runUsesScale)
        WatchPairingLink.shared.publishBrew(mirror, durable: durable)
    }
    #endif

    private func beginRuntime() {
        #if os(watchOS)
        runtime.begin()
        #else
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    private func endRuntime() {
        #if os(watchOS)
        runtime.end()
        #else
        if screen != .done { UIApplication.shared.isIdleTimerDisabled = false }
        #endif
    }
}

/// Brew haptics (design/haptics.md "Brew").
enum BrewHaptics {
    enum Event { case start, done, cue, tick, success, warning }

    @MainActor
    static func play(_ event: Event) {
        #if os(watchOS)
        let type: WKHapticType = switch event {
        case .start: .start
        // The melodic chime, as for a finished shot (OwnedPullControls playCue).
        case .done: .success
        case .cue: .notification
        case .tick: .click
        case .success: .success
        case .warning: .failure
        }
        WKInterfaceDevice.current().play(type)
        #else
        switch event {
        case .start, .done: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .cue: BrewCueHaptic.shared.play()
        case .tick: UISelectionFeedbackGenerator().selectionChanged()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        #endif
    }
}

#if os(iOS)
/// The step cue on the iPhone and iPad: the phone lies on the counter, so a
/// triple tap a single impact can't match; plus the optional step sound
/// (Settings, off by default).
@MainActor
final class BrewCueHaptic {
    static let shared = BrewCueHaptic()
    static let soundKey = "brewStepSound"
    private var engine: CHHapticEngine?

    func play() {
        if UserDefaults.standard.bool(forKey: Self.soundKey) { PullFeedback.shared.play("resolved") }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        do {
            if engine == nil {
                let engine = try CHHapticEngine()
                engine.isAutoShutdownEnabled = true
                engine.resetHandler = { [weak self] in Task { @MainActor in self?.engine = nil } }
                self.engine = engine
            }
            guard let engine else { return }
            try engine.start()
            let taps = [0.0, 0.16, 0.32].map { time in
                CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.8),
                ], relativeTime: time)
            }
            let buzz = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.9),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3),
            ], relativeTime: 0.48, duration: 0.22)
            let player = try engine.makePlayer(with: CHHapticPattern(events: taps + [buzz], parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}
#endif

#if os(watchOS)
/// Keeps the watch app running with the wrist down while a brew is armed
/// or runs (a self-care extended runtime session, WKBackgroundModes).
@MainActor
final class BrewRuntime: NSObject, WKExtendedRuntimeSessionDelegate {
    private var session: WKExtendedRuntimeSession?

    func begin() {
        guard session == nil || session?.state == .invalid else { return }
        let session = WKExtendedRuntimeSession()
        session.delegate = self
        session.start()
        self.session = session
    }

    func end() {
        session?.invalidate()
        session = nil
    }

    nonisolated func extendedRuntimeSession(_ extendedRuntimeSession: WKExtendedRuntimeSession,
                                            didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
                                            error: Error?) {
        let ended = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in
            if let session = self.session, ObjectIdentifier(session) == ended { self.session = nil }
        }
    }

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}
}
#endif

#if DEBUG
extension BrewController {
    /// Screenshots without a scale or a server (`BrewScreenSnapshot`): a
    /// setup, then a pour over run on the clock, running or done.
    func debugStage(_ screen: Screen, variant: String? = nil) {
        setup.doseDg = 150
        setup.waterDg = 2500
        setup.grind = "22"
        setup.waterTempC = 94
        setup.method = BrewMethod.pourover.rawValue
        setup.recipeText = """
        0:00 Bloom to 50 g, swirl
        0:45 Pour to 150 g
        1:15 Pour to 250 g in slow circles, then swirl so the bed lies flat (drawdown 2:30 to 3:00; slow the pour if it runs fast)
        1:45 Stir, then let it draw down
        """
        // "temperature": a half degree set; "temperature-unset": none.
        if variant == "temperature" { setup.waterTempC = 92.5 }
        if variant == "temperature-unset" { setup.waterTempC = nil }
        // "kettle-heating|ready|off|offline|lifted[-noscale]": a smart kettle, as read.
        if let state = variant?.split(separator: "-").dropFirst().first, variant?.hasPrefix("kettle") == true {
            let id = "debugkettle0001"
            kettles = [WebKettle(id: id, name: "Stagg EKG Pro", kind: "stagg_ekg_pro", kindLabel: "Fellow Stagg EKG Pro",
                                 smart: true, address: "10.0.0.5", default: true)]
            setup.kettleID = id
            kettle.debugShow(WebKettleStatus(state: String(state), tempC: state == "lifted" ? nil : (state == "ready" ? 93.1 : 64.2),
                                             targetC: 93), id: id)
        }
        // "kettle-off-noscale": the scale failed too (the issue icon).
        if variant?.hasSuffix("-noscale") == true { scale.disconnect("No scale found.") }
        guard screen != .ready else { return }
        let elapsed: TimeInterval = screen == .done ? 196.7 : 82
        let start = Date.now.addingTimeInterval(-elapsed)
        if screen == .armed {
            run = .armed(at: .now)
            return
        }
        var run = BrewRun.started(at: start, tared: false)
        // "unpoured": the scale was on and read nothing; "lost": the scale went away.
        runUsesScale = variant == "unpoured" || variant == "lost"
        // Bloom 0:02–0:10 to 50 g, pours 0:45–1:00 to 150 g and 1:15–1:32 to 250 g.
        for i in 0...Int(elapsed * 10) {
            let t = Double(i) / 10
            if variant == "unpoured" {
                run.reading(grams: 0.2, at: start.addingTimeInterval(t))
                continue
            }
            let w: Double = switch t {
            case ..<2: 0
            case ..<10: (t - 2) / 8 * 50
            case ..<45: 50
            case ..<60: 50 + (t - 45) / 15 * 100
            case ..<75: 150
            case ..<92: 150 + (t - 75) / 17 * 100
            default: 250
            }
            run.reading(grams: w, at: start.addingTimeInterval(t))
        }
        run.mark(.bloom, at: start.addingTimeInterval(2))
        runSetup = setup
        runBean = ("debug", "Kiamba Ridge")
        self.run = run
        if screen == .done {
            run.mark(.drawdown, at: start.addingTimeInterval(150))
            self.run = run
            // The last brew like this one (3:16 now): "longer" 3:00 (+16 s),
            // "shorter" 3:30 (−14 s), "minute" 2:00 (+1:16), "same" 3:16.9.
            runPreviousDs = switch variant {
            case "longer": 1800
            case "shorter": 2100
            case "minute": 1200
            case "same": 1969
            default: nil
            }
            stop(sendToScale: false)
        }
    }
}
#endif
