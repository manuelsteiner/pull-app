import Foundation

/// Read queries and replies shared with the Hub's Micra protocol.
struct MicraReadings {
    enum Query: String, CaseIterable {
        case machineMode, boilers, tankStatus, smartStandBy

        var request: Data { Data(rawValue.utf8) + Data([0]) }
    }

    struct Boiler: Decodable {
        let id: String
        let current: Double
        let target: Double
        let isEnabled: Bool?
    }

    struct Standby {
        let enabled: Bool
        let minutes: UInt16
        let mode: String
    }

    private(set) var mode: String?
    private(set) var coffee: Boiler?
    private(set) var steam: Boiler?
    private(set) var water: Bool?
    private(set) var standby: Standby?

    var hasValues: Bool { mode != nil || coffee != nil || steam != nil || water != nil || standby != nil }
    var isPartial: Bool { mode == nil || coffee == nil || steam == nil || water == nil || standby == nil }

    static func advertisedName(for serial: String?) -> String? {
        guard let serial = serial?.trimmingCharacters(in: .whitespacesAndNewlines), !serial.isEmpty,
              serial.utf8.allSatisfy({
                  (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
              }) else { return nil }
        return "MICRA_" + serial.uppercased()
    }

    /// Every Micra advertises "MICRA_<serial>"; the hub takes any name with
    /// this prefix (pull-hub `micra::NAME_PREFIX`).
    static let namePrefix = "MICRA"

    /// The name to prefer: "MICRA_<serial>" when the serial is usable, else
    /// just the prefix (any Micra, as the hub does).
    static func expectedName(for serial: String?) -> String {
        advertisedName(for: serial) ?? namePrefix
    }

    /// Any Micra, as the hub: the name starts with "MICRA".
    static func matches(_ name: String?, expected: String) -> Bool {
        guard let name, name.utf8.allSatisfy({ $0 < 128 }) else { return false }
        return name.uppercased().hasPrefix(namePrefix)
    }

    static func isExact(_ name: String?, expected: String) -> Bool {
        guard let name, name.utf8.allSatisfy({ $0 < 128 }) else { return false }
        return name.uppercased() == expected
    }

    static func acceptedAuth(_ data: Data?) -> Bool { data?.first == 0x01 }

    mutating func take(_ query: Query, data: Data) {
        let answer = Data(data.prefix { $0 != 0 })
        let decoder = JSONDecoder()
        switch query {
        case .machineMode:
            let value = try? decoder.decode(String.self, from: answer)
            if let value, ["BrewingMode", "EcoMode", "StandBy"].contains(value) { mode = value }
        case .boilers:
            guard let boilers = try? decoder.decode([Boiler].self, from: answer) else { return }
            coffee = boilers.first { $0.id == "CoffeeBoiler1" && $0.current.isFinite && $0.target.isFinite }
            steam = boilers.first { $0.id == "SteamBoiler" && $0.current.isFinite && $0.target.isFinite }
        case .tankStatus:
            water = (try? decoder.decode(Bool.self, from: answer)) ??
                (try? decoder.decode(String.self, from: answer)).flatMap(Self.bool)
        case .smartStandBy:
            struct Reply: Decodable {
                let mode: String
                let minutes: UInt16
                let enabled: Bool

                private enum CodingKeys: String, CodingKey { case mode, minutes, enabled }

                init(from decoder: Decoder) throws {
                    let values = try decoder.container(keyedBy: CodingKeys.self)
                    mode = try values.decode(String.self, forKey: .mode)
                    minutes = try values.decode(UInt16.self, forKey: .minutes)
                    if let flag = try? values.decode(Bool.self, forKey: .enabled) {
                        enabled = flag
                    } else if let flag = try MicraReadings.bool(values.decode(String.self, forKey: .enabled)) {
                        enabled = flag
                    } else {
                        throw DecodingError.dataCorruptedError(forKey: .enabled, in: values, debugDescription: "Invalid flag")
                    }
                }
            }
            if let value = try? decoder.decode(Reply.self, from: answer), ["PowerOn", "LastBrewing"].contains(value.mode) {
                standby = Standby(enabled: value.enabled, minutes: value.minutes, mode: value.mode)
            }
        }
    }

    private static func bool(_ value: String) -> Bool? {
        switch value {
        case "true": true
        case "false": false
        default: nil
        }
    }
}
