import Foundation

// Scale packets, recipe cues and the armed start of a brew.
// swiftc -parse-as-library Native/ScaleProtocol.swift Native/BrewCore.swift scripts/check-brew-core.swift -o /tmp/check-brew-core
@main
struct CheckBrewCore {
    static var passed = 0

    static func check(_ ok: Bool, _ what: String, file: StaticString = #file, line: UInt = #line) {
        precondition(ok, what, file: file, line: line)
        passed += 1
    }

    /// A Bookoo weight packet: `ms` timer, `hundredths` 0.01 g, sign, battery.
    static func packet(ms: Int, hundredths: Int, negative: Bool = false, battery: UInt8 = 87) -> Data {
        var b = [UInt8](repeating: 0, count: 20)
        b[0] = 0x03; b[1] = 0x0B
        b[2] = UInt8(ms >> 16 & 0xFF); b[3] = UInt8(ms >> 8 & 0xFF); b[4] = UInt8(ms & 0xFF)
        b[5] = 0x01
        b[6] = negative ? 0x2D : 0x2B
        b[7] = UInt8(hundredths >> 16 & 0xFF); b[8] = UInt8(hundredths >> 8 & 0xFF); b[9] = UInt8(hundredths & 0xFF)
        b[13] = battery
        return Data(b)
    }

    static func scale() {
        let d = BookooDriver()
        let r = d.parse(packet(ms: 76_700, hundredths: 25_012))
        check(r == ScaleReading(grams: 250.12, timerMs: 76_700, battery: 87), "weight, timer, battery \(String(describing: r))")
        check(d.parse(packet(ms: 0, hundredths: 150, negative: true))?.grams == -1.5, "negative weight")
        check(d.parse(packet(ms: 0, hundredths: 0, battery: 0xFF))?.battery == nil, "battery out of range")
        check(d.parse(packet(ms: 0, hundredths: 0).prefix(19)) == nil, "short packet")
        var wrongProduct = Array(packet(ms: 0, hundredths: 100)); wrongProduct[0] = 0x02
        check(d.parse(Data(wrongProduct)) == nil, "wrong product byte")
        var noSign = Array(packet(ms: 0, hundredths: 100)); noSign[6] = 0x00
        check(d.parse(Data(noSign)) == nil, "no sign byte")
        check(d.packet(.tare) == Data([0x03, 0x0A, 0x01, 0x00, 0x00, 0x08]), "tare packet")
        check(d.packet(.tareAndStart) == Data([0x03, 0x0A, 0x07, 0x00, 0x00, 0x00]), "tare and start packet")
        check(d.packet(.stopTimer) == Data([0x03, 0x0A, 0x05, 0x00, 0x00, 0x0D]), "stop packet")
        // Names: the scale never takes a ShotStopper, the ShotStopper scan skips the scales.
        check(ScaleDrivers.isScale(name: "BOOKOO_SC 1A2B"), "Bookoo name")
        check(ScaleDrivers.isScale(name: "bookoo_mini"), "lower case")
        check(!ScaleDrivers.isScale(name: "shotStopper"), "ShotStopper is no scale")
        check(!ScaleDrivers.isScale(name: nil) && !ScaleDrivers.isScale(name: "ACAIA"), "unknown names")
        check(d.model(name: "BOOKOO_ULTRA") == "Themis Ultra" && d.model(name: "BOOKOO_MINI") == "Themis Mini", "models")
        check(d.foreign.contains(0xFF13) && !d.foreign.contains(d.notify) && !d.foreign.contains(d.write), "foreign characteristics")

        // The scale's own timer, followed from its readings.
        var watch = ScaleTimerWatch()
        let t0 = Date(timeIntervalSince1970: 1000)
        check(watch.feed(0, at: t0) == nil, "first reading")
        check(watch.feed(0, at: t0 + 0.1) == nil && watch.feed(0, at: t0 + 0.65) == nil && watch.running == false,
              "held at zero: stopped, no event")
        check(watch.feed(100, at: t0 + 0.7) == .started(atMs: 100), "timer moved: started")
        check(watch.feed(200, at: t0 + 0.8) == nil, "still running")
        check(watch.feed(200, at: t0 + 0.9) == nil && watch.feed(200, at: t0 + 1.2) == nil, "a short hold is no stop")
        check(watch.feed(200, at: t0 + 1.45) == .stopped(atMs: 200, since: t0 + 0.9), "held half a second: stopped, backdated")
        check(watch.feed(300, at: t0 + 2) == .started(atMs: 300), "started again")
        check(watch.feed(0, at: t0 + 2.1) == .stopped(atMs: 300, since: t0 + 2.1), "reset: stopped")
    }

    static func cues() {
        let recipe = """
        Hoffmann V60, 15 g to 250 g
        0:00 Bloom to 50 g, swirl
        - 0:45 pour to 150g
        1:15: to 250 grams
        • 1:45 Stir gently
        3:30 drawdown done
        Not a cue: 2 minutes
        10:5 bad seconds
        """
        let cues = BrewCue.parse(recipe)
        check(cues.map(\.atS) == [0, 45, 75, 105, 210], "cue times \(cues.map(\.atS))")
        check(cues.map(\.toG) == [50, 150, 250, nil, nil], "cue weights \(cues.map(\.toG))")
        check(cues[0].text == "Bloom to 50 g, swirl" && cues[2].text == "to 250 grams", "cue text \(cues.map(\.text))")
        check(BrewCue.parse("1:00 b\n0:30 a").map(\.text) == ["a", "b"], "sorted by time")
        check(BrewCue.grams("pour to 62.5 g") == 62.5 && BrewCue.grams("to 62,5g") == 62.5, "decimals")
        check(BrewCue.grams("to 100 gold") == nil && BrewCue.grams("up to 3 pours") == nil, "no unit, no weight")

        // Scaling: the recipe was for 250 g, this brew uses 300 g.
        check(BrewCue.scaled(150, recipeWaterG: 250, waterG: 300) == 180, "scaled up")
        check(BrewCue.scaled(50, recipeWaterG: 250, waterG: 200) == 40, "scaled down")
        check(BrewCue.scaled(50, recipeWaterG: 250, waterG: 333) == 67, "rounded to grams")
        check(BrewCue.scaled(50, recipeWaterG: nil, waterG: 300) == 50, "no recipe water: as written")
        check(BrewCue.scaled(50, recipeWaterG: 0, waterG: 300) == 50, "zero recipe water: as written")
        check(cues[0].display(recipeWaterG: 250, waterG: 300) == "Bloom to 60 g, swirl", "display scaled \(cues[0].display(recipeWaterG: 250, waterG: 300))")
        check(cues[2].display(recipeWaterG: 250, waterG: 200) == "to 200 g", "display grams word")
        check(cues[0].display(recipeWaterG: 250, waterG: 250) == "Bloom to 50 g, swirl", "same water: unchanged")
        check(cues[3].display(recipeWaterG: 250, waterG: 300) == "Stir gently", "no weight: unchanged")
        check(BrewCue.current(cues, elapsed: 44.9) == 0 && BrewCue.current(cues, elapsed: 45) == 1, "current cue")
        check(BrewCue.current([BrewCue(atS: 10, toG: nil, text: "x")], elapsed: 5) == nil, "nothing due yet")
    }

    static func formats() {
        check(brewClock(767) == "1:16" && brewClock(2029) == "3:22" && brewClock(0) == "0:00", "brewClock truncates like the scale")
        check(brewClockInput("3:22") == 2020 && brewClockInput(" 0:48 ") == 480 && brewClockInput("3:22.5") == 2025, "brew time m:ss")
        check(brewClockInput("202") == 2020 && brewClockInput("45.5") == 455 && brewClockInput("3:22,5") == 2025, "brew time seconds")
        check([ "", "3:2", "3:60", "0:00", "0", "a:22", "3:22:01", ":22", "3:22.55", "-1", "1e3"].allSatisfy { brewClockInput($0) == nil }, "brew time rejects")
        check(brewTimer(59.99) == "0:59", "timer truncates")
        // The decimal follows the locale, like every number in the app.
        check(brewRatio(waterDg: 2500, doseDg: 150).map(brewRatioText)?.replacingOccurrences(of: ",", with: ".") == "1:16.7",
              "ratio text")
        check(brewRatio(waterDg: 2500, doseDg: nil) == nil, "no dose, no ratio")
        check(brewWater(2500) == "250" && brewWater(625).replacingOccurrences(of: ",", with: ".") == "62.5", "water")
        let id = newRecordID()
        check(id.count == 15 && id.allSatisfy { $0.isLowercase || $0.isNumber }, "record id")
    }

    static func armedStart() {
        let t0 = Date(timeIntervalSince1970: 2000)
        var run = BrewRun.armed(at: t0)
        // The old weight right after the tare is skipped.
        check(run.armedReading(grams: 312, at: t0 + 0.1) == .waiting, "stale reading after tare")
        var t = t0 + 0.2
        for _ in 0..<10 { check(run.armedReading(grams: 0.1, at: t) == .waiting, "zero"); t += 0.1 }
        // A cup set down: retare, no start.
        check(run.armedReading(grams: 180, at: t) == .retare, "vessel jump retares"); t += 0.1
        for _ in 0..<5 { check(run.armedReading(grams: 0, at: t) == .waiting, "zero after retare"); t += 0.1 }
        // A quick 40 g jump is a vessel too.
        check(run.armedReading(grams: 40, at: t) == .retare, "quick jump retares"); t += 0.1
        for _ in 0..<5 { _ = run.armedReading(grams: 0.2, at: t); t += 0.1 }
        // A real pour: about 4 g/s.
        let pourStart = t - 0.1
        var started: Date?
        var g = 0.2
        for _ in 0..<20 {
            g += 0.4
            if case let .start(at) = run.armedReading(grams: g, at: t) { started = at; break }
            t += 0.1
        }
        check(started == pourStart, "starts at the last near-zero reading \(String(describing: started)) vs \(pourStart)")
        check(run.running && !run.samples.isEmpty && run.samples.first!.t == 0, "carried readings \(run.samples)")
        check(run.samples.last!.w == Int((g * 10).rounded()), "last carried weight")

        // A drift that stops rising doesn't start.
        var still = BrewRun.armed(at: t0)
        var s = t0 + 0.1
        _ = still.armedReading(grams: 0, at: s); s += 0.1
        for w in [1.0, 2.0, 2.6, 2.7, 2.7, 2.7, 2.7, 2.7, 2.7, 2.7] {
            check(still.armedReading(grams: w, at: s) == .waiting, "plateau at \(w)"); s += 0.1
        }
        check(still.armedTooLong(at: t0 + 121) && !still.armedTooLong(at: t0 + 60), "armed limit")
    }

    static func running() {
        let t0 = Date(timeIntervalSince1970: 3000)
        var run = BrewRun.started(at: t0, tared: false)
        for i in 0..<10 { run.reading(grams: Double(i), at: t0 + Double(i) * 0.1) }
        // One second missing.
        for i in 20..<30 { run.reading(grams: Double(i), at: t0 + Double(i) * 0.1) }
        check(run.samples.count == 20 && run.missingSamples == 10, "missing counted \(run.missingSamples)")
        check(run.samplesTotal == 30, "total")
        run.mark(.bloom, at: t0 + 0.5)
        run.stop(at: t0 + 76.7)
        check(run.durationDs == 767, "duration")
        check(run.marks == [BrewMark(t: 5, kind: .bloom)], "marks")
        check(run.waterDg == 290, "water at the stop")
        check(run.elapsed(at: t0 + 500) == 76.7 || abs(run.elapsed(at: t0 + 500) - 76.7) < 0.001, "elapsed stops")

        // The brewer lifted off before the stop: the most it reached.
        var lifted = BrewRun.started(at: t0, tared: false)
        lifted.reading(grams: 250, at: t0 + 1)
        lifted.reading(grams: 30, at: t0 + 1.1)
        lifted.stop(at: t0 + 2)
        check(lifted.waterDg == 2500, "lifted: the peak")

        // Thinning to the server's cap keeps the last sample.
        var long = BrewRun.started(at: t0, tared: false)
        for i in 0..<9000 { long.reading(grams: Double(i) / 100, at: t0 + Double(i) * 0.1) }
        long.stop(at: t0 + 900)
        let up = long.uploadSamples()
        check(up.count <= 6000 && up.last == long.samples.last && up.first == long.samples.first, "thinned \(up.count)")
        check(long.uploadTotal() == up.count, "no gaps: total equals sent")

        // No pour: the scale read nothing all along.
        var dry = BrewRun.started(at: t0, tared: false)
        for i in 0..<50 { dry.reading(grams: 0.3, at: t0 + Double(i) * 0.1) }
        dry.stop(at: t0 + 5)
        check(!dry.poured && dry.waterDg == 3, "no pour: nothing over 2 g")
        check(run.poured, "a pour")

        // A dropout in reach keeps the tare: no offset.
        var dropout = BrewRun.started(at: t0, tared: false)
        dropout.reading(grams: 120, at: t0 + 1)
        dropout.scaleReconnected()
        dropout.reading(grams: 121, at: t0 + 5)
        check(dropout.weightDg == 1210 && !dropout.scaleRestarted, "dropout: weight as read")
        // Power-cycled: back at zero with the brewer on it, the weight carries over.
        var restarted = BrewRun.started(at: t0, tared: false)
        restarted.reading(grams: 120, at: t0 + 1)
        restarted.scaleReconnected()
        restarted.reading(grams: 0.1, at: t0 + 5)
        restarted.reading(grams: 30, at: t0 + 6)
        check(restarted.scaleRestarted && restarted.weightDg == 1500, "restart: carried over \(String(describing: restarted.weightDg))")
        restarted.stop(at: t0 + 7)
        check(restarted.waterDg == 1500, "restart: water includes the carried weight")
    }

    static func main() {
        scale()
        cues()
        formats()
        armedStart()
        running()
        print("brew core: \(passed) checks pass (scale packets, timer, cues, scaling, armed start, samples)")
    }
}
