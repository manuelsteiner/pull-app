import Foundation

// Kettles on pull-web (docs/api.md "Kettles"): what heats a filter brew's
// water. A plain kettle is a name; a smart one (today the Fellow Stagg EKG
// Pro) has an address pull-web talks to. The app, iPad and watch only ever
// talk to pull-web, never to the kettle.

/// `GET /kettles`.
struct WebKettle: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// A smart kind ("stagg_ekg_pro"), or nil for a plain kettle.
    var kind: String?
    var kindLabel: String?
    /// A known kind and an address: shown live, set from PULL.
    var smart: Bool?
    var address: String?
    var note: String?
    /// New brews without an earlier kettle take this one.
    var `default`: Bool?
    var archivedAt: Int?
    var brews: Int?
    /// The chosen drawing's key, nil: automatic (GearPictures.swift).
    var picture: String?
    /// The drawing to show; nil from an older server: no drawing.
    var pictureShown: String?

    var isSmart: Bool { smart == true }
    var isDefault: Bool { self.default == true }
    var typeLabel: String { kindLabel ?? (kind == nil ? "Plain kettle" : WebKettle.label(kind)) }

    /// The smart kinds pull-web can talk to: (kind, label).
    static let kinds: [(id: String, label: String)] = [("stagg_ekg_pro", "Fellow Stagg EKG Pro")]

    static func label(_ kind: String?) -> String {
        guard let kind else { return "Plain kettle" }
        return kinds.first { $0.id == kind }?.label ?? kind
    }
}

/// `GET /kettles/{id}/status`: a reading at most 1.5 s old. Unreachable is
/// `state: "offline"`, not an error.
struct WebKettleStatus: Codable, Equatable, Sendable {
    /// off, heating, ready, lifted (off the base), offline, other.
    var state: String
    var stateLabel: String?
    var mode: String?
    /// The water now, °C (nil off the base or offline).
    var tempC: Double?
    var targetC: Double?
    /// A target asked for that the kettle reaches in exact half degrees once it heats.
    var pendingTargetC: Double?
    var at: Int?
    var error: String?

    static let offline = WebKettleStatus(state: "offline")

    var isOffline: Bool { state == "offline" }
    var isOn: Bool { state == "heating" || state == "ready" }
    /// The target it heats to: one waiting for the half degree first.
    var shownTargetC: Double? { pendingTargetC ?? targetC }

    var label: String {
        if let stateLabel { return stateLabel }
        return switch state {
        case "off": "Off"
        case "heating": "Heating"
        case "ready": "Ready"
        case "lifted": "Off the base"
        case "offline": "Not reachable"
        default: "On"
        }
    }
}

/// `GET /kettles/{id}/settings`: the kettle's own menu.
struct WebKettleSettings: Codable, Equatable, Sendable {
    /// Minutes it holds the temperature (0: off).
    var holdMin: Int
    /// Chime volume 0–10 (0: off).
    var chime: Int
    var preBoil: Bool
    var altitudeM: Int
    /// Display in °C (else °F).
    var celsius: Bool
    /// 0 off, 1 digital, 2 analog.
    var clockMode: Int
}

/// How a kettle reads on the brew screen and its settings page.
enum KettleText {
    /// Targets: 40–100 °C in half degrees.
    static let targetRange: ClosedRange<Double> = 40...100

    static func target(_ celsius: Double) -> Double {
        (min(max(celsius, targetRange.lowerBound), targetRange.upperBound) * 2).rounded() / 2
    }

    /// What Heat from the Brew screen heats to: the screen's temperature, as
    /// a target (half degrees), when it's within `targetRange`; else the
    /// kettle's own (pending, else current). `send` when the kettle has
    /// another target, current or pending: it goes before the heat.
    static func heatTarget(screen: Double?, kettle: WebKettleStatus?) -> (celsius: Double?, send: Double?) {
        let own = kettle?.shownTargetC
        guard let screen, screen.isFinite, targetRange.contains(screen) else { return (own, nil) }
        let want = target(screen)
        if let own, abs(own - want) < 0.05 { return (want, nil) }
        return (want, want)
    }

    /// "93°", "92.5°" (a target); the water in whole degrees.
    static func degrees(_ celsius: Double, half: Bool = true) -> String {
        let value = half ? (celsius * 2).rounded() / 2 : celsius.rounded()
        return value.formatted(.number.precision(.fractionLength(0...1))) + "°"
    }

    /// "64.2 °C", or a dash.
    static func reading(_ celsius: Double?) -> String {
        celsius.map { $0.formatted(.number.precision(.fractionLength(1))) + " °C" } ?? "–"
    }

    /// Still heating, by Pull's rule for the Micra (`PullMicraStatus`):
    /// the water more than 1.5 °C under the target. A kettle put back on its
    /// base at 92 of 93 °C tops up without blocking; heating without a
    /// readable temperature counts as heating. Only this blocks a brew's
    /// start: off, off the base, offline and no reading never do.
    static func heats(_ status: WebKettleStatus?) -> Bool {
        guard let status, status.state == "heating" else { return false }
        guard let water = status.tempC, let target = status.shownTargetC else { return true }
        return water + 1.5 < target
    }

    /// Where the hold prompt goes while it heats, as Pull's
    /// "Heating 47 → 93 °C"; "Heating" when a value is missing.
    static func heating(_ status: WebKettleStatus?) -> String {
        guard let water = status?.tempC, let target = status?.shownTargetC, water.isFinite, target.isFinite else {
            return "Heating"
        }
        return "Heating \(water.formatted(.number.precision(.fractionLength(0)))) → \(celsius(target)) °C"
    }

    /// The line under the hold pill when it isn't heating: "Kettle ready at
    /// 93 °C", "Kettle off the base", "Kettle offline". Nil before the first
    /// reading, and off (the pill says "Kettle is off, hold to heat").
    static func context(_ status: WebKettleStatus?) -> String? {
        guard let status else { return nil }
        switch status.state {
        case "offline": return "Kettle offline"
        case "lifted": return "Kettle off the base"
        case "off": return nil
        case "ready", "heating":
            // Heating within 1.5 °C of the target is topping up: ready.
            guard let shown = status.shownTargetC ?? status.tempC else { return "Kettle ready" }
            return "Kettle ready at \(celsius(shown)) °C"
        default: return status.tempC.map { "Kettle \(celsius($0)) °C" }
        }
    }

    /// What the ready screen's primary action does: the hold, the watch's
    /// double tap and VoiceOver's action alike.
    enum Primary: Equatable { case heat, start, nothing }

    /// - status: the smart kettle's last reading (nil: none yet, or a plain
    ///   kettle or none chosen, `smart` false).
    /// - heating: it still heats by a current reading (`BrewKettle.heats`).
    /// - waiting: a Heat is on its way, or sent and no reading shows it yet
    ///   (bounded by the caller to about 10 s).
    /// - ready: the ready screen could act (on screen, wrist up, paired).
    ///
    /// Off: heat, like Pull's "Hold to wake"; a brew can't start. A Heat on
    /// its way or heating: nothing (never a brew, a second Heat or Switch
    /// off). Off the base, offline, no reading, a plain kettle or none: the
    /// brew, as always (lift the kettle or pick another to brew without it).
    static func primary(_ status: WebKettleStatus?, smart: Bool, heating: Bool, waiting: Bool,
                        ready: Bool) -> Primary {
        guard ready else { return .nothing }
        if smart {
            if waiting || heating { return .nothing }
            if status?.state == "off" { return .heat }
        }
        return .start
    }

    /// A Heat counts as on its way (the screen says "Heating" and the start
    /// waits) while one is being sent or was sent and no reading shows it
    /// yet. A Switch off on its way never does: the screen keeps what it
    /// showed until the next reading.
    static func heatWaiting(switching: Bool, switchingOn: Bool?, heatSent: Bool) -> Bool {
        heatSent || (switching && switchingOn == true)
    }

    /// Pull's ready cue: the block ended because the kettle got there
    /// (ready, or topping up within 1.5 °C), not because it went off,
    /// was lifted or went offline.
    static func becameReady(wasHeating: Bool, heats: Bool, state: String?) -> Bool {
        wasHeating && !heats && (state == "ready" || state == "heating")
    }

    /// "93", "92.5": a target in half degrees, no unit.
    private static func celsius(_ value: Double) -> String {
        ((value * 2).rounded() / 2).formatted(.number.precision(.fractionLength(0...1)))
    }

    /// The dot beside the status: ready green, heating amber, else grey.
    enum Dot { case green, amber, grey }

    static func dot(_ status: WebKettleStatus?) -> Dot {
        switch status?.state {
        case "ready": .green
        case "heating": .amber
        default: .grey
        }
    }
}

/// The brew's water temperature: what the Temperature row allows, what a
/// brew records when the smart kettle measured it, and how a recorded
/// reading comes back as a set temperature.
enum BrewWater {
    /// The Temperature row in Next brew.
    static let range: ClosedRange<Double> = 60...100

    /// What a brew records: the kettle's reading when it lies in the brew
    /// range (an off kettle with cold water, or one still heating, doesn't
    /// count), else the temperature set.
    static func recorded(measured: Double?, set: Double?) -> Double? {
        guard let measured, range.contains(measured) else { return set }
        return measured
    }

    /// A brew that recorded a reading over what was set.
    struct Pair: Equatable {
        var measured: Double
        var set: Double
    }

    /// A carried-over temperature (`/brews/defaults`) as the next set
    /// temperature: the one set for it when it is this device's last
    /// reading, else rounded to half a degree, so readings never drift
    /// into the set temperature.
    static func carried(_ value: Double?, remembered: Pair?) -> Double? {
        guard let value else { return nil }
        if let remembered, remembered.measured == value { return remembered.set }
        return (value * 2).rounded() / 2
    }

    private static let measuredKey = "brewWaterMeasured"
    private static let setKey = "brewWaterSet"

    /// The last pair this device recorded.
    static var remembered: Pair? {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: measuredKey) != nil, defaults.object(forKey: setKey) != nil else { return nil }
            return Pair(measured: defaults.double(forKey: measuredKey), set: defaults.double(forKey: setKey))
        }
        set {
            let defaults = UserDefaults.standard
            if let newValue {
                defaults.set(newValue.measured, forKey: measuredKey)
                defaults.set(newValue.set, forKey: setKey)
            } else {
                defaults.removeObject(forKey: measuredKey)
                defaults.removeObject(forKey: setKey)
            }
        }
    }

    /// Remembers the pair when the brew recorded a reading, not the set value.
    static func remember(recorded: Double?, set: Double?) {
        guard let recorded, let set, recorded != set else { return }
        remembered = Pair(measured: recorded, set: set)
    }
}
