import Foundation

// The brew outbox on disk and the POST /brews body.
// swiftc -parse-as-library Native/WebBean.swift Native/BrewCore.swift Native/BrewWebModels.swift scripts/check-brew-outbox.swift -o /tmp/check-brew-outbox
@main
struct CheckBrewOutbox {
    static func brew(_ id: String, at startedAt: Int) -> OwnedBrew {
        var brew = OwnedBrew(id: id, startedAt: startedAt, durationDs: 767)
        brew.method = "pourover"
        brew.beanId = "bean1"
        brew.waterDg = 2500
        brew.yieldDg = 2105
        brew.doseDg = 150
        brew.prep = [WebPrepStep(toolId: "wdt", setting: nil, name: "WDT"), WebPrepStep(toolId: "rinse", setting: "hot")]
        brew.samples = [BrewSample(t: 0, w: 0), BrewSample(t: 10, w: 400)]
        brew.samplesTotal = 3
        brew.marks = [BrewMark(t: 5, kind: .bloom), BrewMark(t: 700, kind: .drawdown)]
        return brew
    }

    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("brew-outbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let queue = OwnedBrewQueue(directory: dir)
        let home = URL(string: "https://pull.example")!
        let other = URL(string: "https://other.example")!

        try queue.save(.init(origin: home, deviceID: "phone", brew: brew("bbbbbbbbbbbbbbb", at: 200)))
        try queue.save(.init(origin: home, deviceID: "phone", brew: brew("aaaaaaaaaaaaaaa", at: 100)))
        try queue.save(.init(origin: other, deviceID: "phone", brew: brew("ccccccccccccccc", at: 50)))
        try queue.save(.init(origin: home, deviceID: "watch", brew: brew("ddddddddddddddd", at: 60)))
        // Not a brew: ignored, not fatal.
        try Data("{".utf8).write(to: dir.appendingPathComponent("broken.json"))

        let mine = try queue.entries(origin: home, deviceID: "phone")
        precondition(mine.map(\.brew.id) == ["aaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbb"], "oldest first, this server and device")

        // A rating on the done screen while the brew still waits.
        let amended = try queue.amend("aaaaaaaaaaaaaaa") { $0.rating = 4; $0.note = "sweet" }
        precondition(amended)
        precondition(queue.entry("aaaaaaaaaaaaaaa")?.brew.rating == 4)
        let missing = try queue.amend("zzzzzzzzzzzzzzz") { $0.rating = 1 }
        precondition(!missing, "gone up already: false")

        // Round trip keeps everything.
        precondition(queue.entry("bbbbbbbbbbbbbbb")?.brew == brew("bbbbbbbbbbbbbbb", at: 200))

        try queue.remove("aaaaaaaaaaaaaaa")
        try queue.remove("aaaaaaaaaaaaaaa")
        let left = try queue.entries(origin: home, deviceID: "phone")
        precondition(left.map(\.brew.id) == ["bbbbbbbbbbbbbbb"])

        // The upload body: snake keys, pairs, only what is known.
        var b = brew("eeeeeeeeeeeeeee", at: 300)
        b.note = ""
        b.rating = 3
        let body = b.uploadBody
        precondition(body["id"] as? String == "eeeeeeeeeeeeeee" && body["source"] as? String == "phone")
        precondition(body["duration_ds"] as? Int == 767 && body["water_dg"] as? Int == 2500 && body["dose_dg"] as? Int == 150)
        precondition(body["note"] == nil, "an empty note stays out")
        precondition(body["yield_dg"] as? Int == 2105, "in the cup goes up as yield_dg")
        var dry = b
        dry.yieldDg = nil
        precondition(dry.uploadBody["yield_dg"] == nil, "no weight in the cup: left out")
        let decoded = try JSONDecoder().decode(OwnedBrew.self, from: JSONEncoder().encode(b))
        precondition(decoded.yieldDg == 2105, "the outbox keeps the weight in the cup")
        precondition(body["brewer_id"] == nil && body["grind"] == nil, "unknown fields stay out for the carry-over")
        precondition(body["samples_total"] as? Int == 3)
        precondition((body["samples"] as? [[Int]]) == [[0, 0], [10, 400]])
        let marks = body["marks"] as? [[Any]]
        precondition(marks?.count == 2 && marks?[0][0] as? Int == 5 && marks?[0][1] as? String == "bloom")
        precondition(marks?[1][1] as? String == "drawdown")
        let prep = body["prep"] as? [[String: Any]]
        precondition(prep?[0]["tool_id"] as? String == "wdt" && prep?[0]["setting"] == nil && prep?[0]["name"] == nil)
        precondition(prep?[1]["setting"] as? String == "hot")
        precondition(JSONSerialization.isValidJSONObject(body), "serialisable")

        // The kettle: its id; "No kettle" over kettles there are as null; else left out.
        precondition(body["kettle_id"] == nil, "no kettle chosen: the carry-over")
        var kettled = b
        kettled.kettleId = "kkkkkkkkkkkkkkk"
        precondition(kettled.uploadBody["kettle_id"] as? String == "kkkkkkkkkkkkkkk")
        var unkettled = b
        unkettled.noKettle = true
        precondition(unkettled.uploadBody["kettle_id"] is NSNull, "no kettle: null, not the carry-over")
        precondition(JSONSerialization.isValidJSONObject(unkettled.uploadBody))
        let kettledBack = try JSONDecoder().decode(OwnedBrew.self, from: JSONEncoder().encode(kettled))
        precondition(kettledBack.kettleId == "kkkkkkkkkkkkkkk")

        // Brews without a curve: no samples keys at all.
        let bare = OwnedBrew(id: "fffffffffffffff", startedAt: 1, durationDs: 10).uploadBody
        precondition(bare["samples"] == nil && bare["samples_total"] == nil && bare["marks"] == nil && bare["prep"] == nil)
        print("brew outbox: queue order, amend, round trip, remove, upload body")
    }
}
