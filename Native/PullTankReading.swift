import Foundation

struct PullTankMachine: Codable, Equatable, Sendable {
    let origin: URL
    let id: String
    let advertisedName: String

    struct Configured: Decodable, Equatable, Sendable {
        let id: String
        let model: String
        let serial: String?
        let hasBleToken: Bool
        /// Archived machines are never the one a pull uses (nil: older hubs).
        var archivedAt: TimeInterval? = nil
    }

    static func onlyMicra(_ machines: [Configured]) -> Configured? {
        let active = machines.filter { $0.archivedAt == nil }
        guard active.count == 1, let machine = active.first,
              machine.model.localizedCaseInsensitiveContains("Micra") else { return nil }
        return machine
    }

    static func resolve(_ machines: [Configured], origin: URL) -> Self? {
        guard let machine = onlyMicra(machines), machine.hasBleToken else { return nil }
        return Self(origin: origin, id: machine.id, advertisedName: MicraReadings.expectedName(for: machine.serial))
    }
}

struct PullTankReading: Codable, Equatable, Sendable {
    static let lifetime: TimeInterval = 30

    let machine: PullTankMachine
    let hasWater: Bool
    let at: Date

    func water(for expected: PullTankMachine?, now: Date, reachable: Bool = true) -> Bool? {
        let age = now.timeIntervalSince(at)
        guard reachable, machine == expected, age >= 0, age < Self.lifetime else { return nil }
        return hasWater
    }
}


enum PullMicraStatus: Equatable {
    case standby(current: Double?)
    case heating(current: Double?, target: Double?)
    case ready

    var blocksStart: Bool { self != .ready }

    var isStandby: Bool {
        if case .standby = self { return true }
        return false
    }

    static func reported(mode: String?, current: Double?, target: Double?, boilerStatus: String? = nil) -> Self? {
        if mode == "StandBy" { return .standby(current: current) }
        guard mode == "BrewingMode" else { return nil }
        if let current, let target {
            return current + 1.5 < target ? .heating(current: current, target: target) : .ready
        }
        if boilerStatus == "Heating" { return .heating(current: current, target: target) }
        return boilerStatus == "Ready" ? .ready : nil
    }
}
