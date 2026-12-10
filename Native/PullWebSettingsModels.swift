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
        busy = true
        error = nil
        self.notice = nil
        defer { busy = false }
        do {
            let result = try await request(credential)
            guard !Task.isCancelled, session == library.sessionID else { return }
            apply(result)
            self.notice = notice
        } catch {
            guard !Task.isCancelled, session == library.sessionID else { return }
            if !library.handleRevocation(error, credential: credential) {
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
    case "detergent": "Detergent backflush"
    default: raw.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
