import SwiftUI

struct WebMachineFailure: LocalizedError, Decodable {
    let error: String?

    var errorDescription: String? {
        switch error {
        case "not_configured": "Connect the La Marzocco account in Pull Web."
        case "signin", "policy": "Open the machine in Pull Web to review the La Marzocco connection."
        case "timeout": "The machine did not confirm the change. Read again before retrying."
        case "offline", "unreachable": "Pull Web could not reach the machine."
        case "range", "inactive_mode": "The machine does not accept that setting or value."
        case "rejected": "La Marzocco refused the change."
        default: "Pull Web could not complete the request."
        }
    }
}

struct WebMachine: Decodable, Identifiable {
    let id: String
    let name: String
    let model: String
    let serial: String?
    let hasBleToken: Bool
    let lmUsername: String?
    let cloud: Cloud?
    let preExtraction: PreExtraction?
    /// Added with machines as managed gear; nil from older hubs.
    let note: String?
    /// Unix s; archived machines are kept for old shots only.
    let archivedAt: TimeInterval?
    /// Espresso shots recorded on this machine; nil from older hubs.
    let shots: Int?
    /// The chosen drawing's key, nil: automatic (GearPictures.swift).
    let picture: String?
    /// The drawing to show; nil from an older server: no drawing.
    let pictureShown: String?

    var isArchived: Bool { archivedAt != nil }

    struct Cloud: Decodable {
        let connected: Bool
        let status: Status?
        let coffeeBoiler: Coffee?
        let steamBoiler: Steam?
        let backflush: Backflush?
        let plumbIn: Plumbing?
        let smartStandby: Standby?
        let earlyStart: Enabled?
        let wakeUps: WakeUps?
        let firmware: [Firmware]?
        let autoUpdate: Bool?
        let wifiRssi: Int?
        let counters: Counters?
        let error: String?
        let at: TimeInterval?
        let detailsAt: TimeInterval?

        struct Status: Decodable {
            let status: String?
            let mode: String?
            let modes: [String]?
            let brewingSince: TimeInterval?
            let lastCoffeeAt: TimeInterval?
            let lastFlushAt: TimeInterval?
        }
        struct Coffee: Decodable {
            let status: String?
            let target: Double?
            let min: Double?
            let max: Double?
            let step: Double?
            let readyAt: TimeInterval?
        }
        struct Steam: Decodable {
            let status: String?
            let enabled: Bool?
            let canSwitch: Bool?
            let level: String?
            let levels: [String]?
            let readyAt: TimeInterval?
        }
        struct Backflush: Decodable { let status: String?; let lastStartedAt: TimeInterval? }
        struct Plumbing: Decodable { let on: Bool? }
        struct Enabled: Decodable { let enabled: Bool? }
        struct Standby: Decodable {
            let enabled: Bool?
            let minutes: Int?
            let min: Int?
            let max: Int?
            let after: String?
            let afters: [String]?
        }
        struct WakeUps: Decodable { let steamSupported: Bool?; let schedules: [Schedule] }
        struct Schedule: Decodable, Identifiable {
            let id: String
            let enabled: Bool?
            let onMinute: Int?
            let offMinute: Int?
            let steam: Bool?
            let days: [String]?
        }
        struct Firmware: Decodable { let part: String?; let version: String?; let status: String? }
        struct Counters: Decodable { let coffees: Int?; let flushes: Int? }

        func isCurrent(at now: Date) -> Bool {
            guard connected, error == nil, let at else { return false }
            return abs(now.timeIntervalSince1970 - at) < 300
        }
    }

    struct PreExtraction: Decodable {
        let mode: String?
        let modes: [String]?
        let prebrew: Times?
        let preinfusion: Times?
        let limits: Limits?
        let step: Double?
        let error: String?
        let at: TimeInterval?

        struct Times: Decodable {
            let secondsIn: Double?
            let secondsOut: Double?
            enum CodingKeys: String, CodingKey { case secondsIn = "in", secondsOut = "out" }
        }
        struct Limits: Decodable { let prebrew: Window?; let preinfusion: Window? }
        struct Window: Decodable {
            let secondsIn: [Double]?
            let secondsOut: [Double]?
            enum CodingKeys: String, CodingKey { case secondsIn = "in", secondsOut = "out" }
        }
    }
}

#if os(iOS)
struct WebCare: Decodable {
    let unit: String
    let backflushEvery: Int?
    let detergentEvery: Int?
    let due: Due
    let log: [Entry]?

    struct Due: Decodable { let backflush: Interval?; let detergent: Interval? }
    struct Interval: Decodable { let due: Bool; let left: Int; let unit: String }
    struct Entry: Decodable, Identifiable {
        let id: String
        let kind: String
        let at: TimeInterval
        let source: String
        let note: String?
    }
}

struct WebGeneralSettings: Decodable {
    let timeZone: String
    let restWindows: [String: [Int]]
}

struct WebSettingsZone: Decodable, Identifiable {
    let name: String
    let city: String
    let region: String
    var id: String { name }
}

struct WebSettingsRoster: Decodable {
    struct Entry: Decodable, Identifiable {
        let id: String
        let name: String
        let platform: String?
        let kind: String?
        let version: String?
        let online: Bool?
        let lastSeenAt: TimeInterval?
        let archivedAt: TimeInterval?
        let defaultForNew: Bool?
        let setting: String?
        let note: String?
        /// A prep tool's mode: "espresso", "filter" or "both".
        let mode: String?
        /// A prep tool's chosen drawing (nil: automatic) and the one to show
        /// (nil from an older server, and for everything else here).
        let picture: String?
        let pictureShown: String?
        /// A grinder's or prep tool's records: espresso shots and filter brews
        /// together (the server keeps the key `shots`), shown as "brews".
        let shots: Int?
        /// A hub's last battery report (firmware 0.1.62 on); nil before the first.
        let battery: HubBattery?
    }

    /// As Pull Web words it (`pull-ui/src/ui.rs`, `battery_text`, `battery_low`).
    struct HubBattery: Decodable {
        let percent: Int?
        let power: String?
        let at: TimeInterval?

        /// "73%", "73%, charging", "100%, on USB"; nil with nothing to say.
        var text: String? {
            switch (percent, power) {
            case let (p?, "charging"): "\(p)%, charging"
            case let (p?, "charged"): "\(p)%, on USB"
            case let (p?, _): "\(p)%"
            case (nil, "charging"): "Charging"
            case (nil, "charged"): "On USB"
            default: nil
            }
        }

        /// The hub's own warning: on battery at 15 % or less.
        var low: Bool { (percent ?? 100) <= 15 && (power == nil || power == "battery") }

        var symbol: String {
            if power == "charging" { return "battery.100percent.bolt" }
            if power == "charged" { return "powerplug" }
            switch percent ?? 0 {
            case ...15: return "battery.0percent"
            case ...40: return "battery.25percent"
            case ...65: return "battery.50percent"
            case ...90: return "battery.75percent"
            default: return "battery.100percent"
            }
        }
    }
    let devices: [Entry]?
    let hubs: [Entry]?
    let grinders: [Entry]?
    let prepTools: [Entry]?
}

@MainActor @Observable
final class WebSettingsOperation {
    private(set) var busy = false
    private(set) var error: String?
    private(set) var notice: String?

    func run<Value>(_ library: PullWebLibrary, session: UUID, notice: String? = nil,
                    request: (PullWebCredential) async throws -> Value,
                    apply: (Value) -> Void) async {
        guard !busy, session == library.sessionID, let credential = library.credential else { return }
        // The last error or notice stays until this result replaces it, so
        // the page doesn't move while it loads or saves.
        busy = true
        defer { busy = false }
        do {
            let result = try await request(credential)
            guard !Task.isCancelled, session == library.sessionID else { return }
            apply(result)
            error = nil
            self.notice = notice
        } catch {
            guard !Task.isCancelled, session == library.sessionID else { return }
            self.notice = nil
            if library.handleRevocation(error, credential: credential) {
                self.error = nil
            } else {
                self.error = (error as? WebMachineFailure)?.errorDescription ?? PullWebError.message(error)
            }
        }
    }
}

@MainActor
func webSettingsURL(_ library: PullWebLibrary, path: String, fragment: String? = nil) -> URL? {
    guard let origin = library.credential?.origin,
          var components = URLComponents(url: origin, resolvingAgainstBaseURL: false) else { return nil }
    components.path = path
    components.fragment = fragment
    return components.url
}

#endif

func machineText(_ raw: String) -> String {
    switch raw {
    case "BrewingMode": "On"
    case "StandBy": "Standby"
    case "LastBrewing": "Last brew"
    case "PowerOn", "PoweredOn": "Power on"
    case "PreBrewing": "Pre-brew"
    case "PreInfusion": "Pre-infusion"
    case "Level1": "Level 1"
    case "Level2": "Level 2"
    case "Level3": "Level 3"
    case "Disabled": "Off"
    case "HeatingUp", "Heating": "Heating"
    case "detergent": "Detergent backflush"
    default: raw.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
