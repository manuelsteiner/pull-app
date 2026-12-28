import Foundation

// Machines as gear (docs/api.md "Machines"): the default machine of a typed-in
// shot, archived machines out of the owned-pull pick, and `machine_id` on the
// shots this device uploads (only when known), with and without the new fields.
// The machine page's inline numbers (MachineEdits): one send after the taps,
// in order, none lost.
// swiftc -parse-as-library Native/PullMachineChoice.swift Native/MachineEdits.swift Native/MicraReadings.swift Native/PullTankReading.swift \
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

        checkEdits()

        if failures > 0 { print("\(failures) failure(s)"); exit(1) }
        print("check-machines: ok")
    }

    /// The machine page's number rows: what goes out, and when.
    static func checkEdits() {
        typealias Edits = MachineEdits<String>
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
        func sent(_ edits: inout Edits, _ confirmed: [String: Double]) -> [String] {
            var out: [String] = []
            while let job = edits.start(confirmed: { confirmed[$0] }) {
                switch job {
                case let .number(key, value): out.append(key + "=" + String(format: "%g", value))
                case let .other(name): out.append(name)
                }
                edits.finished()
            }
            return out
        }

        // Several taps: one send, 0.8 s after the last, with the last value.
        var e = Edits()
        e.tap("coffee_target", value: 93.5, confirmed: 93, at: at(0))
        e.tap("coffee_target", value: 94, confirmed: 93, at: at(0.5))
        e.tap("coffee_target", value: 94.5, confirmed: 93, at: at(1.0))
        expect(e.shown("coffee_target", confirmed: 93) == 94.5, "the row shows the last tap at once")
        e.ripen(at: at(1.7))
        expect(sent(&e, ["coffee_target": 93]).isEmpty, "nothing before 0.8 s after the last tap")
        expect(e.due == at(1.8), "due 0.8 s after the last tap")
        e.ripen(at: at(1.8))
        expect(sent(&e, ["coffee_target": 93]) == ["coffee_target=94.5"], "one send with the last value")
        expect(e.isIdle, "nothing left after the send")

        // Back to the start: nothing goes out.
        e = Edits()
        e.tap("coffee_target", value: 93.5, confirmed: 93, at: at(0))
        e.tap("coffee_target", value: 93, confirmed: 93, at: at(0.3))
        expect(e.pending == nil && e.due == nil, "back at the confirmed value: nothing waits")
        e.ripen(at: at(5))
        expect(sent(&e, ["coffee_target": 93]).isEmpty, "back at the confirmed value: nothing sent")

        // Rounding to 2 decimals, as the machine takes it.
        e = Edits()
        e.tap("prebrew.in", value: 0.1 + 0.2, confirmed: 0.3, at: at(0))
        expect(e.pending == nil, "0.1 + 0.2 is 0.3 after rounding")
        e.tap("prebrew.in", value: 1.234, confirmed: 0.3, at: at(0))
        expect(e.pending?.value == 1.23, "rounded to 2 decimals")

        // Refused, timed out or failed: the row is back at the confirmed value.
        e = Edits()
        e.tap("smart_standby_minutes", value: 40, confirmed: 30, at: at(0))
        e.ripen(at: at(1))
        let job = e.start { _ in 30 }
        if case let .number(key, value)? = job {
            expect(key == "smart_standby_minutes" && value == 40, "the job is the tapped value")
        } else { expect(false, "a job to send") }
        expect(e.shown("smart_standby_minutes", confirmed: 30) == 40, "while sending, the row keeps the sent value")
        expect(e.isSending("smart_standby_minutes"), "the row shows it is sending")
        expect(e.start { _ in 30 } == nil, "one job at a time")
        e.finished()
        expect(e.shown("smart_standby_minutes", confirmed: 30) == 30, "after a refusal, the confirmed value")
        expect(!e.isSending("smart_standby_minutes"), "no spinner after the refusal")
        expect(e.shown("smart_standby_minutes", confirmed: 45) == 45, "after success, what the machine reports")

        // Leaving the page (or the background): sent at once.
        e = Edits()
        e.tap("coffee_target", value: 92, confirmed: 93, at: at(0))
        e.flush()
        expect(e.due == nil, "flushed: nothing waits")
        expect(sent(&e, ["coffee_target": 93]) == ["coffee_target=92"], "flushed: sent without the wait")

        // Two rows: both sent, in the order they were changed.
        e = Edits()
        e.tap("coffee_target", value: 94, confirmed: 93, at: at(0))
        e.tap("smart_standby_minutes", value: 35, confirmed: 30, at: at(0.4))
        expect(e.shown("coffee_target", confirmed: 93) == 94, "the first row keeps its value while the second waits")
        expect(e.isSending("coffee_target"), "the first row is queued, with its spinner")
        e.ripen(at: at(1.2))
        expect(sent(&e, ["coffee_target": 93, "smart_standby_minutes": 30]) == ["coffee_target=94", "smart_standby_minutes=35"],
               "two rows: both, in order")

        // A switch during the wait: after the number, not instead of it.
        e = Edits()
        e.tap("coffee_target", value: 94, confirmed: 93, at: at(0))
        e.add("steam")
        e.tap("prebrew.out", value: 2, confirmed: 1, at: at(0.2))
        e.add("power")
        expect(sent(&e, ["coffee_target": 93, "prebrew.out": 1]) == ["coffee_target=94", "steam", "prebrew.out=2", "power"],
               "numbers and switches in the order they were made")

        // A switch while a number is on its way: queued behind it.
        e = Edits()
        e.tap("coffee_target", value: 94, confirmed: 93, at: at(0))
        e.flush()
        _ = e.start { _ in 93 }
        e.add("steam")
        expect(e.start { _ in 93 } == nil, "the switch waits for the number")
        e.finished()
        expect(sent(&e, [:]) == ["steam"], "then the switch goes")

        // A reading while the row waits: the row keeps the value being edited.
        e = Edits()
        e.tap("coffee_target", value: 95, confirmed: 93, at: at(0))
        expect(e.shown("coffee_target", confirmed: 92) == 95, "a reading doesn't overwrite the edited value")
        e.ripen(at: at(1))
        expect(sent(&e, ["coffee_target": 92]) == ["coffee_target=95"], "the edited value goes out after the reading")
        e.tap("coffee_target", value: 96, confirmed: 95, at: at(2))
        e.ripen(at: at(3))
        expect(sent(&e, ["coffee_target": 96]).isEmpty, "a reading that already says the edited value: nothing sent")

        // The session ends: nothing waits.
        e = Edits()
        e.tap("coffee_target", value: 94, confirmed: 93, at: at(0))
        e.add("steam")
        e.clear()
        expect(e.isIdle && sent(&e, [:]).isEmpty, "cleared")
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
