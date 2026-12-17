import Foundation

// Machines as gear (docs/api.md "Machines"): the default machine of a typed-in
// shot, archived machines out of the owned-pull pick, and `machine_id` on the
// shots this device uploads (only when known), with and without the new fields.
// swiftc -parse-as-library Native/PullMachineChoice.swift Native/MicraReadings.swift Native/PullTankReading.swift \
//   Native/ShotSample.swift Native/ShotStopperCapture.swift Native/ShotStopperRemote.swift Native/WatchHoldContact.swift \
//   scripts/check-machines.swift -o /tmp/check-machines
@main
struct CheckMachines {
    static var failures = 0

    static func expect(_ ok: Bool, _ why: String) {
        if !ok { failures += 1; print("FAIL: " + why) }
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    static func configured(_ json: String) throws -> [PullTankMachine.Configured] {
        try decoder().decode([PullTankMachine.Configured].self, from: Data(json.utf8))
    }

    static func main() throws {
        // Default machine for a typed-in shot.
        let pick = PullMachineChoice.defaultForNewShot
        expect(pick([nil, "b", "a"], ["a", "b"]) == "b", "the newest shot with a machine")
        expect(pick(["x"], ["a"]) == "a", "an archived last machine falls back to the only active one")
        expect(pick(["x"], ["a", "b"]) == nil, "no default among several active machines")
        expect(pick([], ["a"]) == "a", "the only active machine")
        expect(pick([], []) == nil, "no machines")

        struct M { let id: String; let name: String; let archived: Bool }
        let list = [M(id: "2", name: "micra", archived: false), M(id: "1", name: "Linea", archived: true),
                    M(id: "3", name: "Micra", archived: false)]
        let sorted = PullMachineChoice.sorted(list, name: \.name, id: \.id).map(\.id)
        expect(sorted == ["1", "2", "3"], "by name, case ignored, then id: \(sorted)")
        let offered = PullMachineChoice.offered(list, current: nil, id: \.id, archived: \.archived).map(\.id)
        expect(offered == ["2", "3"], "archived machines aren't offered")
        let kept = PullMachineChoice.offered(list, current: "1", id: \.id, archived: \.archived).map(\.id)
        expect(kept.contains("1"), "a shot's archived machine stays offered")

        // GET /machines from an older hub (no archived_at) and a newer one.
        let old = try configured(#"[{"id":"m1","name":"Micra","model":"Linea Micra","serial":"MR1","has_ble_token":true}]"#)
        expect(PullTankMachine.onlyMicra(old)?.id == "m1", "older hub: the only Micra")
        let new = try configured(#"""
        [{"id":"m1","name":"Micra","model":"Linea Micra","serial":"MR1","has_ble_token":true,"note":"","archived_at":null,"shots":40},
         {"id":"m2","name":"Old","model":"Linea Micra","serial":"MR0","has_ble_token":false,"note":"sold","archived_at":1790000000,"shots":3}]
        """#)
        expect(PullTankMachine.onlyMicra(new)?.id == "m1", "an archived machine doesn't stop the owned pull")
        let none = try configured(#"[{"id":"m2","name":"Old","model":"Linea Micra","has_ble_token":true,"archived_at":1}]"#)
        expect(PullTankMachine.onlyMicra(none) == nil, "an archived Micra is never driven")

        // `machine_id` on an owned shot: sent when known, left out otherwise.
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        func body(_ machine: String?) throws -> [String: Any] {
            guard let shot = OwnedStopperShot.make(start: .now, duration: 290, target: 36, beanID: nil, manual: false,
                                                   machineID: machine, capture: completed(), origin: .local) else {
                throw CocoaError(.coderInvalidValue)
            }
            return try JSONSerialization.jsonObject(with: encoder.encode(shot)) as? [String: Any] ?? [:]
        }
        expect(try body("m1")["machine_id"] as? String == "m1", "the driven machine is sent")
        expect(try body(nil).keys.contains("machine_id") == false, "no machine_id when unknown: the hub picks")

        // An outbox entry saved before this change still decodes.
        let saved = #"{"id":"abc","startedAt":1,"durationDs":290,"targetG":36,"ended":"auto"}"#
        let restored = try JSONDecoder().decode(OwnedStopperShot.self, from: Data(saved.utf8))
        expect(restored.machineId == nil, "old outbox entries decode without a machine")

        if failures > 0 { print("\(failures) failure(s)"); exit(1) }
        print("check-machines: ok")
    }

    /// A finished capture the app may save (as check-shot-capture builds it).
    static func completed() -> StopperCapture {
        var capture = StopperCapture()
        capture.receive(.idle)
        capture.receive(.brewing)
        for t in 0...30 {
            let w = UInt16(t * 10)
            capture.receive(StopperSample(Data([UInt8(t), 0, UInt8(t), 0, UInt8(w & 0xff), UInt8(w >> 8)]))!)
        }
        capture.receive(.stopped)
        capture.receive(StopperYield.measured(300))
        capture.receive(.completed)
        return capture
    }
}
