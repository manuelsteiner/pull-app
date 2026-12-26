import Foundation

// The kettle chip and its readings (KettleText), and the status JSON.
// swiftc -parse-as-library Native/KettleModels.swift scripts/check-kettle.swift -o /tmp/check-kettle
@main
struct CheckKettle {
    static func status(_ json: String) throws -> WebKettleStatus {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(WebKettleStatus.self, from: Data(json.utf8))
    }

    static func main() throws {
        // In the device's own decimal separator (92,5 in German).
        func n(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

        // What blocks a brew's start: only heating, by Pull's rule (1.5 °C under the target).
        let heating = try status(#"{"state":"heating","state_label":"Heating","mode":"S_Heat","temp_c":64.2,"target_c":93.0,"pending_target_c":null,"at":1,"error":null}"#)
        precondition(KettleText.heats(heating), "heating at 64 of 93 blocks")
        precondition(KettleText.heating(heating) == "Heating 64 → 93 °C", KettleText.heating(heating))
        precondition(KettleText.dot(heating) == .amber)
        let topping = try status(#"{"state":"heating","temp_c":92,"target_c":93}"#)
        precondition(!KettleText.heats(topping), "back on the base at 92 of 93: no block")
        precondition(KettleText.context(topping) == "Kettle ready at 93 °C")
        do { let s = try status(#"{"state":"heating","temp_c":91.4,"target_c":93}"#); precondition(KettleText.heats(s), "91.4 of 93 still heats") }
        let blind = try status(#"{"state":"heating","temp_c":null,"target_c":93}"#)
        precondition(KettleText.heats(blind), "heating without a temperature counts as heating")
        precondition(KettleText.heating(blind) == "Heating")
        let pending = try status(#"{"state":"heating","temp_c":70,"target_c":93.3,"pending_target_c":92.5}"#)
        precondition(KettleText.heating(pending) == "Heating 70 → \(n(92.5)) °C", "the pending target first")
        let ready = try status(#"{"state":"ready","temp_c":91.8,"target_c":93}"#)
        precondition(!KettleText.heats(ready), "ready is always ready")
        precondition(KettleText.context(ready) == "Kettle ready at 93 °C")
        precondition(KettleText.dot(ready) == .green)
        let off = try status(#"{"state":"off","temp_c":40,"target_c":93}"#)
        precondition(!KettleText.heats(off) && KettleText.context(off) == nil, "off: the pill says it")
        let lifted = try status(#"{"state":"lifted","mode":"S_Standby","temp_c":null,"target_c":93}"#)
        precondition(!KettleText.heats(lifted) && KettleText.context(lifted) == "Kettle off the base")
        precondition(KettleText.dot(lifted) == .grey && lifted.label == "Off the base" && !lifted.isOn)
        let offline = try status(#"{"state":"offline","error":"No answer from the kettle."}"#)
        precondition(!KettleText.heats(offline) && KettleText.context(offline) == "Kettle offline")
        precondition(!KettleText.heats(nil) && KettleText.context(nil) == nil, "no reading: no block, no line")
        do { let s = try status(#"{"state":"other","temp_c":50.4}"#); precondition(!KettleText.heats(s) && KettleText.context(s) == "Kettle \(n(50.5)) °C") }

        // The primary action (hold, double tap, VoiceOver): off heats, never a brew.
        func act(_ status: WebKettleStatus?, smart: Bool = true, heating: Bool? = nil, waiting: Bool = false,
                 ready: Bool = true) -> KettleText.Primary {
            KettleText.primary(status, smart: smart, heating: heating ?? KettleText.heats(status),
                               waiting: waiting, ready: ready)
        }
        precondition(act(off) == .heat, "off: hold to heat, no brew")
        precondition(act(off, heating: false) == .heat, "off from an expired reading: still heat")
        precondition(act(off, ready: false) == .nothing, "wrist down, not paired: nothing")
        precondition(act(off, waiting: true) == .nothing, "Heat on its way: no brew, no second Heat")
        precondition(act(ready, waiting: true) == .nothing, "Heat sent, its reading not in yet")
        precondition(act(heating) == .nothing && act(blind) == .nothing, "heating: blocked, never switched off")
        precondition(act(heating, heating: false) == .start, "an expired heating reading doesn't block")
        precondition(act(topping) == .start, "topping up at 92 of 93: brew")
        precondition(act(ready) == .start)
        precondition(act(lifted) == .start && act(offline) == .start && act(nil) == .start,
                     "off the base, offline, no reading: brew")
        precondition(act(nil, smart: false) == .start && act(off, smart: false) == .start, "plain kettle or none: brew")
        precondition(act(nil, smart: false, waiting: true) == .start)
        precondition(act(nil, smart: false, ready: false) == .nothing)

        // Only a Heat on its way waits; a Switch off keeps the screen as it was.
        precondition(KettleText.heatWaiting(switching: true, switchingOn: true, heatSent: false), "Heat being sent")
        precondition(KettleText.heatWaiting(switching: false, switchingOn: true, heatSent: true), "Heat sent, no reading yet")
        precondition(!KettleText.heatWaiting(switching: true, switchingOn: false, heatSent: false), "Switch off: no \"Heating\"")
        precondition(!KettleText.heatWaiting(switching: false, switchingOn: false, heatSent: false))
        precondition(!KettleText.heatWaiting(switching: false, switchingOn: nil, heatSent: false))
        do {
            // Switching off a ready kettle: still ready (the brew may start); a heating one stays blocked.
            let waiting = KettleText.heatWaiting(switching: true, switchingOn: false, heatSent: false)
            precondition(act(ready, waiting: waiting) == .start && act(heating, waiting: waiting) == .nothing)
        }

        // The ready cue: once, when the block ends because it got there.
        precondition(KettleText.becameReady(wasHeating: true, heats: false, state: "ready"), "old heating, then ready")
        precondition(KettleText.becameReady(wasHeating: true, heats: false, state: "heating"), "topping up")
        precondition(!KettleText.becameReady(wasHeating: true, heats: false, state: "off"), "old heating, then off")
        precondition(!KettleText.becameReady(wasHeating: true, heats: false, state: "lifted"))
        precondition(!KettleText.becameReady(wasHeating: true, heats: false, state: "offline"))
        precondition(!KettleText.becameReady(wasHeating: true, heats: false, state: nil))
        precondition(!KettleText.becameReady(wasHeating: false, heats: false, state: "ready"), "no block before: no cue")
        precondition(!KettleText.becameReady(wasHeating: true, heats: true, state: "heating"))

        // Targets: 40–100 °C in half degrees.
        precondition(KettleText.target(92.4) == 92.5 && KettleText.target(93) == 93)
        precondition(KettleText.target(30) == 40 && KettleText.target(120) == 100)
        precondition(KettleText.reading(64.2) == 64.2.formatted(.number.precision(.fractionLength(1))) + " °C")
        precondition(KettleText.reading(nil) == "–")

        // What a brew records: the reading only within the brew range.
        precondition(BrewWater.range == 60...100)
        precondition(BrewWater.recorded(measured: 92.7, set: 93) == 92.7)
        precondition(BrewWater.recorded(measured: 35, set: 93) == 93, "a cold kettle keeps the set temperature")
        precondition(BrewWater.recorded(measured: 100.4, set: 93) == 93)
        precondition(BrewWater.recorded(measured: nil, set: 93) == 93)
        precondition(BrewWater.recorded(measured: 50, set: nil) == nil)

        // The carry-over: this device's reading comes back as what was set,
        // another device's is rounded to half a degree.
        let pair = BrewWater.Pair(measured: 92.7, set: 93)
        precondition(BrewWater.carried(92.7, remembered: pair) == 93, "the remembered set value")
        precondition(BrewWater.carried(92.7, remembered: nil) == 92.5, "no pair: rounded")
        precondition(BrewWater.carried(91.8, remembered: pair) == 92, "another reading: rounded")
        precondition(BrewWater.carried(94, remembered: pair) == 94)
        precondition(BrewWater.carried(nil, remembered: pair) == nil)
        let saved = BrewWater.remembered
        BrewWater.remember(recorded: 93, set: 93)
        precondition(BrewWater.remembered == saved, "no reading, nothing remembered")
        BrewWater.remember(recorded: 92.7, set: 93)
        precondition(BrewWater.remembered == pair)
        BrewWater.remembered = saved

        // The kettle list.
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let k = try decoder.decode(WebKettle.self, from: Data(#"{"id":"kkkkkkkkkkkkkkk","name":"Stagg","kind":"stagg_ekg_pro","kind_label":"Fellow Stagg EKG Pro","smart":true,"address":"10.0.0.5","note":"","default":true,"archived_at":null,"brews":3,"created_at":1}"#.utf8))
        precondition(k.isSmart && k.isDefault && k.typeLabel == "Fellow Stagg EKG Pro" && k.brews == 3)
        let plain = try decoder.decode(WebKettle.self, from: Data(#"{"id":"ppppppppppppppp","name":"Hario","kind":null,"kind_label":null,"smart":false,"address":"","note":"","default":false,"archived_at":null,"brews":0,"created_at":1}"#.utf8))
        precondition(!plain.isSmart && plain.typeLabel == "Plain kettle")
        // Heat from the Brew screen heats to the screen's temperature.
        do {
            let off93 = try status(#"{"state":"off","temp_c":41,"target_c":93}"#)
            func plan(_ screen: Double?, _ kettle: WebKettleStatus?) -> (Double?, Double?) {
                let p = KettleText.heatTarget(screen: screen, kettle: kettle)
                return (p.celsius, p.send)
            }
            precondition(plan(92, off93) == (92, 92), "kettle at 93, screen 92: heat to 92, sent first")
            precondition(plan(92.5, off93) == (92.5, 92.5), "a half degree: 92.5 sent")
            precondition(plan(93, off93) == (93, nil), "the kettle's already: nothing sent, Heat to 93")
            let pending = try status(#"{"state":"off","temp_c":41,"target_c":92.2,"pending_target_c":92.5}"#)
            precondition(plan(92.5, pending) == (92.5, nil), "92.5 already pending: nothing sent")
            precondition(plan(92, pending) == (92, 92), "another pending: the screen's sent")
            precondition(plan(nil, off93) == (93, nil), "no temperature on screen: the kettle's own")
            precondition(plan(30, off93) == (93, nil) && plan(101, off93) == (93, nil),
                         "outside 40–100: the kettle's own, nothing sent")
            precondition(plan(.nan, off93) == (93, nil), "not a number: the kettle's own")
            precondition(plan(92.3, off93) == (92.5, 92.5), "a temperature between half degrees: as a target")
            precondition(plan(92, nil) == (92, 92), "no reading yet: the screen's, sent")
            precondition(plan(nil, nil) == (nil, nil), "nothing known: plain Heat")
            let blind = try status(#"{"state":"off"}"#)
            precondition(plan(92, blind) == (92, 92), "a kettle without a target: the screen's, sent")
        }
        print("check-kettle: ok")
    }
}
