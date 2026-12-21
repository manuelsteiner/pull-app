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
        let heating = try status(#"{"state":"heating","state_label":"Heating","mode":"S_Heat","temp_c":64.2,"target_c":93.0,"pending_target_c":null,"at":1,"error":null}"#)
        precondition(KettleText.chip(heating) == "Kettle 64° → 93° · heating", KettleText.chip(heating) ?? "nil")
        precondition(KettleText.dot(heating) == .amber)
        let pending = try status(#"{"state":"heating","temp_c":70,"target_c":93.3,"pending_target_c":92.5}"#)
        // In the device's own decimal separator (92,5 in German).
        let half = 92.5.formatted(.number.precision(.fractionLength(0...1)))
        precondition(KettleText.chip(pending) == "Kettle 70° → \(half)° · heating", "the pending target first")
        let ready = try status(#"{"state":"ready","temp_c":91.8,"target_c":93}"#)
        precondition(KettleText.chip(ready) == "93° · ready")
        precondition(KettleText.dot(ready) == .green)
        do { let s = try status(#"{"state":"off","temp_c":40,"target_c":93}"#); precondition(KettleText.chip(s) == "Kettle off · Heat") }
        do { let s = try status(#"{"state":"offline","error":"No answer from the kettle."}"#); precondition(KettleText.chip(s) == "Kettle offline") }
        let lifted = try status(#"{"state":"lifted","mode":"S_Standby","temp_c":null,"target_c":93}"#)
        precondition(KettleText.chip(lifted) == "Off the base" && KettleText.dot(lifted) == .grey)
        precondition(lifted.label == "Off the base" && !lifted.isOn)
        precondition(KettleText.chip(nil) == nil, "nothing before the first reading")
        do { let s = try status(#"{"state":"other","temp_c":50.4}"#); precondition(KettleText.chip(s) == "Kettle 50°") }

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
        print("check-kettle: ok")
    }
}
