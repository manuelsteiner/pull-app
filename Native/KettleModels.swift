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

    /// "93°", "92.5°" (a target); the water in whole degrees.
    static func degrees(_ celsius: Double, half: Bool = true) -> String {
        let value = half ? (celsius * 2).rounded() / 2 : celsius.rounded()
        return value.formatted(.number.precision(.fractionLength(0...1))) + "°"
    }

    /// "64.2 °C", or a dash.
    static func reading(_ celsius: Double?) -> String {
        celsius.map { $0.formatted(.number.precision(.fractionLength(1))) + " °C" } ?? "–"
    }

    /// The brew screen's chip: "Kettle 64° → 93° · heating", "93° · ready",
    /// "Kettle off · Heat", "Kettle offline", "Off the base". Nil before the
    /// first reading.
    static func chip(_ status: WebKettleStatus?) -> String? {
        guard let status else { return nil }
        let target = status.shownTargetC.map { degrees($0) }
        let water = status.tempC.map { degrees($0, half: false) }
        switch status.state {
        case "offline": return "Kettle offline"
        case "lifted": return "Off the base"
        case "off": return "Kettle off · Heat"
        case "heating":
            let arrow = [water, target].compactMap { $0 }.joined(separator: " → ")
            return arrow.isEmpty ? "Kettle heating" : "Kettle \(arrow) · heating"
        case "ready": return "\(target ?? water ?? "Kettle") · ready"
        default: return water.map { "Kettle \($0)" } ?? "Kettle on"
        }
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
