import Foundation

// Scale packets, recipe cues, the armed start of a brew, the next brew's
// targets and its temperature from the bag (BrewBag).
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

    static func nextBrew() {
        let recipe = BrewTargets(doseDg: 180, waterDg: 3000, waterTempC: 93)
        let own = BrewTargets(doseDg: 160, waterDg: 2600, waterTempC: 96)
        check(BrewTargets.next(recipe: recipe, own: own) == recipe, "a recipe's numbers win")
        check(BrewTargets.next(recipe: BrewTargets(doseDg: 180), own: own)
              == BrewTargets(doseDg: 180, waterDg: 2600, waterTempC: 96), "what the recipe lacks: the brewer's own target")
        check(BrewTargets.next(recipe: nil, own: own) == own, "no recipe: the brewer's own target")
        check(BrewTargets.next(recipe: nil, own: nil) == BrewTargets(doseDg: 150, waterDg: 2500, waterTempC: nil),
              "nothing set: 15 g and 250 g")
        // A recipe brew leaves the own targets alone; one without a recipe sets them.
        let set = BrewTargets(doseDg: 170, waterDg: 2800, waterTempC: 95)
        check(BrewTargets.own(after: set, withRecipe: true, before: own) == own, "recipe brew: own targets kept")
        check(BrewTargets.own(after: set, withRecipe: false, before: own) == set, "own brew: what was set")
        // Repeated brews with a recipe start from the recipe each time (no drift).
        var targets = BrewTargets.next(recipe: recipe, own: own)
        for _ in 0..<3 {
            let saved = BrewTargets.own(after: targets, withRecipe: true, before: own)
            targets = BrewTargets.next(recipe: recipe, own: saved)
        }
        check(targets == recipe, "no drift with a recipe")

        struct Item { let id: String; let archived: Bool }
        let items = [Item(id: "a", archived: false), Item(id: "b", archived: false), Item(id: "z", archived: true)]
        check(brewChoices(items, selected: nil, id: \.id, archived: \.archived).map(\.id) == ["a", "b"], "live only")
        check(brewChoices(items, selected: "z", id: \.id, archived: \.archived).map(\.id) == ["a", "b", "z"],
              "the picked archived one stays, last")
        check(brewRecipeFits("pourover", method: "pourover"), "same method fits")
        check(!brewRecipeFits("aeropress", method: "pourover"), "another method does not")
        check(brewRecipeFits("aeropress", method: nil) && brewRecipeFits("aeropress", method: ""), "no method: all fit")
    }

    static func comparable() {
        func brew(_ id: String, bean: String? = "bag", brewer: String? = "v60", recipe: String? = nil,
                  at: Double, ds: Int) -> BrewComparable {
            BrewComparable(id: id, beanID: bean, brewerID: brewer, recipeID: recipe, at: at, durationDs: ds)
        }
        let brews = [
            brew("old", at: 100, ds: 1800),
            brew("new", at: 300, ds: 1900),
            brew("recipe", recipe: "r1", at: 400, ds: 2000),
            brew("other-bag", bean: "bag2", at: 500, ds: 2100),
            brew("other-brewer", brewer: "kalita", at: 600, ds: 2200),
            brew("no-brewer", brewer: nil, at: 650, ds: 2250),
        ]
        check(BrewComparable.previous(brews, beanID: "bag", brewerID: "v60", recipeID: nil)?.id == "new",
              "newest with the same bag, brewer and no recipe")
        check(BrewComparable.previous(brews, beanID: "bag", brewerID: "v60", recipeID: "r1")?.id == "recipe",
              "a recipe matches only that recipe")
        check(BrewComparable.previous(brews, beanID: "bag", brewerID: "v60", recipeID: "r2") == nil, "no brew with that recipe")
        check(BrewComparable.previous(brews, beanID: "bag", brewerID: nil, recipeID: nil)?.id == "no-brewer",
              "no brewer matches only no brewer")
        check(BrewComparable.previous(brews, beanID: nil, brewerID: "v60", recipeID: nil) == nil, "no bag: nothing")
        check(BrewComparable.previous([brew("zero", at: 900, ds: 0)] + brews, beanID: "bag", brewerID: "v60",
                                      recipeID: nil)?.id == "new", "a brew without a time doesn't count")
        // Truncated like the clocks: 3:22.9 against 3:22.0 is the same time.
        check(brewTimeDifference(2029, previous: 2020) == nil, "same clock: no difference")
        check(brewTimeDifference(2039, previous: 2029) == 1, "3:23.9 vs 3:22.9: +1 s, not rounded")
        check(brewTimeDifference(2020, previous: 2039) == -1, "3:22.0 vs 3:23.9: -1 s")
        check(brewTimeDifference(2000, previous: nil) == nil, "nothing to compare")
        check(brewDifferenceText(12) == ("+12", "s") && brewDifferenceText(-8) == ("\u{2212}8", "s"), "under a minute")
        check(brewDifferenceText(65) == ("+1:05", "") && brewDifferenceText(-60) == ("\u{2212}1:00", ""), "a minute or more")
    }

    /// A curve from (t, w) pairs.
    static func curve(_ pairs: [(Int, Int)]) -> [BrewSample] { pairs.map { BrewSample(t: $0.0, w: $0.1) } }

    /// Settled weight: a swirl's spike, a lifted brewer, still pouring (the server's `brew` tests).
    static func settledWater() {
        // The last pour to 252.1 g, a swirl (257.1, down to ~200, back), then 251.9 by the stop.
        var swirl: [(Int, Int)] = (0...700).map { ($0, min(max($0 - 20, 0) * 5, 2521)) }
        for w in [2571, 2555, 2336, 2085, 2005, 2108, 2033, 2214, 2432] {
            for _ in 0..<5 { swirl.append((swirl.count, w)) }
        }
        for _ in 0..<750 { swirl.append((swirl.count, 2519)) }
        let samples = curve(swirl)
        let stop = samples.last!.t
        let facts = BrewFacts(samples: samples, stopDs: stop)
        check(facts.pours.count == 1, "swirl: one pour, not two \(facts.pours)")
        check(facts.pours.first.map { $0.endDs < 600 } == true, "swirl: the pour ends before the swirl")
        check(facts.drawdownDs == stop - (facts.pours.first?.endDs ?? 0), "swirl: drawdown from the pour's end \(String(describing: facts.drawdownDs))")
        check((facts.peakRate ?? 99) < 10, "swirl: peak rate is the pour's \(String(describing: facts.peakRate))")
        check(BrewSettle.waterDg(samples) == 2519, "swirl: water is the settled weight \(String(describing: BrewSettle.waterDg(samples)))")
        let midSwirl = Array(samples.dropLast(760))
        check(BrewSettle.waterDg(midSwirl) == 2521, "stopped mid-swirl: the weight before it \(String(describing: BrewSettle.waterDg(midSwirl)))")
        let off = samples + curve((1...4).map { (stop + $0, 0) })
        check(BrewSettle.waterDg(off) == 2519, "brewer off at the stop: the settled weight")
        let lifted = samples + curve((1...39).map { (stop + $0, 609) })
        check(BrewSettle.waterDg(lifted) == 2519, "brewer lifted, the rest settled: the settled weight before")

        // Lifted to swirl: strongly negative for 3 s, then back.
        let lift = Array(samples.prefix(701)) + curve((701...730).map { ($0, -3900) }) + curve((731...1500).map { ($0, 2520) })
        let liftFacts = BrewFacts(samples: lift, stopDs: 1500)
        check(liftFacts.pours.count == 1, "lifted to swirl: one pour \(liftFacts.pours)")
        check(BrewSettle.waterDg(lift) == 2520, "lifted to swirl: water \(String(describing: BrewSettle.waterDg(lift)))")

        // Still pouring at the stop: the stop's weight.
        let pouring = Array(samples.prefix(300))
        check(BrewSettle.waterDg(pouring) == pouring.last!.w, "still pouring: the stop's weight")
        check(BrewSettle.waterDg(curve([(0, 0), (1, 3)])) == 3, "two readings: the last")

        // The run uses the same rule.
        let t0 = Date(timeIntervalSince1970: 5000)
        var run = BrewRun.started(at: t0, tared: false)
        for p in swirl { run.reading(grams: Double(p.1) / 10, at: t0 + Double(p.0) / 10) }
        run.stop(at: t0 + Double(stop) / 10)
        check(run.waterDg == 2519, "run: swirl water \(String(describing: run.waterDg))")
    }

    static func heatHold() {
        var hold = BrewHeatHold()
        check(!hold.holds(kettleID: "k"), "hold: nothing before a heat")
        hold.started(kettleID: "k")
        check(hold.holds(kettleID: "k") && !hold.holds(kettleID: "other") && !hold.holds(kettleID: nil),
              "hold: for the kettle heated, not another")
        hold.reported(on: false, kettleID: "k")
        check(hold.holds(kettleID: "k"), "hold: still off before it came on (the heat on its way)")
        hold.reported(on: true, kettleID: "k")
        hold.reported(on: false, kettleID: "other")
        check(hold.holds(kettleID: "k"), "hold: another kettle's reading changes nothing")
        hold.timedOut(kettleID: "k")
        check(hold.holds(kettleID: "k"), "hold: no time-out once it came on")
        hold.reported(on: false, kettleID: "k")
        check(!hold.holds(kettleID: "k"), "hold: ends when it reads off after on (off elsewhere, hold ran out)")

        hold.started(kettleID: "k")
        hold.end()
        check(!hold.holds(kettleID: "k"), "hold: ends when switched off here, another kettle, done")
        hold.started(kettleID: "k")
        hold.failed(kettleID: "other")
        check(hold.holds(kettleID: "k"), "hold: another kettle's failure changes nothing")
        hold.failed(kettleID: "k")
        check(!hold.holds(kettleID: "k"), "hold: ends when the heat was refused")
        hold.started(kettleID: "k")
        hold.timedOut(kettleID: "k")
        check(!hold.holds(kettleID: "k"), "hold: ends when it never came on")

        // A new bag or brewer while it heats.
        hold.started(kettleID: "k")
        hold.reported(on: true, kettleID: "k")
        hold.setupChanged()
        check(!hold.holds(kettleID: "k"), "hold: a new bag or brewer: the temperature is worked out again")
        hold.setupChanged()
        check(hold.settle(kettleID: "k") && hold.holds(kettleID: "k"),
              "hold: a second change before the first settled: the new temperature still goes to the kettle")
        check(!hold.settle(kettleID: "k"), "hold: settles once")
        hold.reported(on: false, kettleID: "k")
        check(!hold.holds(kettleID: "k"), "hold: seen on before the change: off after it ends it")
        hold.started(kettleID: "k")
        hold.setupChanged()
        check(!hold.settle(kettleID: "other") && !hold.holds(kettleID: "other") && !hold.holds(kettleID: "k"),
              "hold: another kettle by then: nothing goes to it")
        hold.started(kettleID: "k")
        hold.setupChanged()
        hold.reported(on: true, kettleID: "k")
        hold.reported(on: false, kettleID: "k")
        check(!hold.settle(kettleID: "k"), "hold: off while the change waits: nothing goes to the kettle")
        hold.started(kettleID: "k")
        hold.setupChanged()
        hold.failed(kettleID: "k")
        check(!hold.settle(kettleID: "k"), "hold: the heat refused while the change waits: nothing sent")
        var idle = BrewHeatHold()
        idle.setupChanged()
        check(!idle.settle(kettleID: "k"), "hold: a change without a heat sends nothing")
    }

    /// `value(of:within:)`: the limit holds however long the task takes,
    /// and the task goes on.
    static func deadline() async {
        let slow = Task<Int?, Never> {
            try? await Task.sleep(for: .seconds(30))
            return 1
        }
        var clock = ContinuousClock.now
        let none = await value(of: slow, within: .milliseconds(200))
        var took = ContinuousClock.now - clock
        check(none == nil && took < .seconds(1), "limit: a 30 s task gives nil at 0.2 s (took \(took))")
        check(!slow.isCancelled, "limit: the task goes on past it")
        slow.cancel()

        let later = Task<Int?, Never> {
            try? await Task.sleep(for: .milliseconds(500))
            return 7
        }
        let early = await value(of: later, within: .milliseconds(100))
        check(early == nil, "limit: nil at the limit")
        check(await later.value == 7, "limit: its value still comes afterwards")

        let fast = Task<Int?, Never> {
            try? await Task.sleep(for: .milliseconds(20))
            return 3
        }
        clock = ContinuousClock.now
        let quick = await value(of: fast, within: .seconds(10))
        took = ContinuousClock.now - clock
        check(quick == 3 && took < .seconds(2), "limit: a quick task's value at once (took \(took))")
        check(await value(of: Task<Int?, Never> { nil }, within: .seconds(10)) == nil, "limit: a task's own nil")

        let slow2 = Task<Int?, Never> {
            try? await Task.sleep(for: .seconds(30))
            return 1
        }
        clock = ContinuousClock.now
        let waiter = Task { await value(of: slow2, within: .seconds(30)) }
        try? await Task.sleep(for: .milliseconds(100))
        waiter.cancel()
        let cancelled = await waiter.value
        took = ContinuousClock.now - clock
        check(cancelled == nil && took < .seconds(2) && !slow2.isCancelled,
              "limit: the caller cancelled: nil at once, the task goes on (took \(took))")
        slow2.cancel()
        // Many at once: each resumes once.
        var results: [Int?] = []
        for i in 0..<200 {
            let t = Task<Int?, Never> { i % 2 == 0 ? i : nil }
            results.append(await value(of: t, within: .milliseconds(i % 3 == 0 ? 0 : 50)))
        }
        check(results.count == 200, "limit: 200 quick waits, each resumed once")
    }

    static func main() async {
        scale()
        cues()
        formats()
        armedStart()
        running()
        nextBrew()
        comparable()
        settledWater()
        bagTemperature()
        heatHold()
        await deadline()
        print("brew core: \(passed) checks pass (scale packets, timer, cues, scaling, armed start, samples, next brew, comparable brew, settled water, bag temperature, heat hold, limit)")
    }

    static func src(_ id: String, bean: String? = "A", recipe: String? = "r1", method: String? = "pourover",
                    at: Double, temp: Double?) -> BrewTempSource {
        BrewTempSource(id: id, beanID: bean, recipeID: recipe, method: method, at: at, waterTempC: temp)
    }

    static func bagTemperature() {
        let recipe = BrewTargets(doseDg: 150, waterDg: 2500, waterTempC: 93)
        let own = BrewTargets(doseDg: 160, waterDg: 2600, waterTempC: 96)
        func next(_ brews: [BrewTempSource], bean: String = "A", recipeID: String? = "r1",
                  recipe r: BrewTargets? = recipe, method: String? = "pourover",
                  known: BrewSetTemperatures = .init()) -> Double? {
            BrewTargets.next(recipe: r, own: own, recipeID: recipeID, method: method,
                             bag: BrewBag(beanID: bean, brews: brews, known: known)).waterTempC
        }

        // Rule 1: the newest brew of this bag with this recipe, any brewer.
        let history = [src("a1", at: 100, temp: 92), src("b1", bean: "B", at: 200, temp: 93),
                       src("a0", at: 50, temp: 90)]
        check(next(history) == 92, "bag A, same recipe: its last brew's 92")
        check(next(history, bean: "B") == 93, "bag B, same recipe: 93")
        check(next([src("a2", at: 300, temp: nil)] + history) == 92, "a brew without a temperature is skipped")
        check(next(history, bean: "C") == 93, "a new bag starts at the recipe's temperature")
        // Dose and water stay the recipe's.
        let full = BrewTargets.next(recipe: recipe, own: own, recipeID: "r1", method: "pourover",
                                    bag: BrewBag(beanID: "A", brews: history))
        check(full.doseDg == 150 && full.waterDg == 2500 && full.waterTempC == 92, "only the temperature follows the bag")

        // Rule 2: another recipe on the same bag starts from its own number.
        let aero = BrewTargets(doseDg: 150, waterDg: 2200, waterTempC: 99)
        check(next(history, recipeID: "aero", recipe: aero, method: "aeropress") == 99,
              "92 from a pour over never goes into a 99 °C AeroPress recipe")
        check(next(history + [src("x", recipe: "aero", method: "aeropress", at: 400, temp: 98)],
                   recipeID: "aero", recipe: aero, method: "aeropress") == 98, "the AeroPress recipe's own last brew")

        // Rule 3: no recipe, or one without a temperature: the same method.
        check(next(history, recipeID: nil, recipe: nil) == 92, "no recipe: the newest pour over on the bag")
        check(next(history, recipeID: "r2", recipe: BrewTargets(doseDg: 150, waterDg: 2500)) == 92,
              "a recipe without a temperature: the newest pour over on the bag")
        check(next(history, recipeID: nil, recipe: nil, method: "immersion") == 96,
              "no brew with this method: rule 4")
        let mixed = [src("p", recipe: nil, method: "pourover", at: 10, temp: 91),
                     src("i", recipe: nil, method: "immersion", at: 20, temp: 95)]
        check(next(mixed, recipeID: nil, recipe: nil) == 91, "only the same method counts")

        // Rule 4: the brewer's own target.
        check(next([], recipeID: nil, recipe: nil) == 96, "nothing on the bag: the brewer's own")
        check(next([], recipeID: "r2", recipe: BrewTargets(doseDg: 150)) == 96, "recipe without one, no brews: own")

        // No bag: as before.
        check(BrewTargets.next(recipe: recipe, own: own, recipeID: "r1", method: "pourover", bag: nil).waterTempC == 93,
              "no bag: the recipe's")
        check(BrewTargets.next(recipe: nil, own: own, recipeID: nil, method: "pourover", bag: nil).waterTempC == 96,
              "no bag, no recipe: own")
        check(BrewTargets.next(recipe: recipe, own: own) == recipe, "the old call is unchanged")

        // Set versus measured: this device's set value while the record is what it recorded.
        var known = BrewSetTemperatures()
        known.remember(id: "k1", recorded: 91.6, set: 92)
        known.remember(id: "same", recorded: 93, set: 93)
        check(known.entries.count == 1, "kept only when the reading differs from the set value")
        let kettle = [src("k1", at: 500, temp: 91.6)]
        check(next(kettle, known: known) == 92, "the kettle read 91.6: what was set, 92")
        check(next(kettle) == 91.5, "another device's 91.6: rounded to half a degree")
        check(next([src("k1", at: 500, temp: 90)], known: known) == 90, "corrected on Pull Web to 90: that wins")
        check(next([src("k1", at: 500, temp: 90.3)], known: known) == 90.5, "a correction to 90.3: rounded")
        // Brews from before 26 Dec 2026 have no entry: the record, rounded.
        // (The single pair kept then, say 92 read for 93 set, says nothing
        // of which brew it was: a brew set to 92 that recorded 92 stays 92.)
        let before = BrewBag(beanID: "A", brews: [src("old", at: 1, temp: 92)])
        check(before.temperature(recipeID: "r1", recipeTempC: 90, method: nil, own: nil) == 92,
              "a record from before without an entry: 92 stays 92")
        check(BrewBag(beanID: "A", brews: [src("old", at: 1, temp: 92.7)])
                .temperature(recipeID: "r1", recipeTempC: 90, method: nil, own: nil) == 92.5,
              "a record from before without an entry: 92.7 rounded to 92.5")
        // Bounded.
        var many = BrewSetTemperatures()
        for i in 0..<150 { many.remember(id: "b\(i)", recorded: 91.6, set: 92) }
        check(many.entries.count == BrewSetTemperatures.limit && many.set(for: "b149", recorded: 91.6) == 92
              && many.set(for: "b0", recorded: 91.6) == nil, "the newest 100 kept")
        let round = try! JSONDecoder().decode(BrewSetTemperatures.self, from: JSONEncoder().encode(known))
        check(round == known, "stored and read back")

        // The sources: the server's list, the outbox, the brew just finished.
        let server = [src("s1", at: 100, temp: 92)]
        let queued = [src("q1", at: 200, temp: 91), src("s1", at: 100, temp: 95)]
        let merged = BrewBag.merged(server: server, cached: [], outbox: queued, finished: nil)
        check(merged.count == 2 && merged.first { $0.id == "s1" }?.waterTempC == 92,
              "the server's copy wins over the outbox's")
        check(next(merged) == 91, "an outbox brew counts (the newest)")
        let finished = src("f1", at: 300, temp: 90)
        check(BrewBag.merged(server: nil, cached: server, outbox: [], finished: finished).contains(finished),
              "offline: the brew just finished counts, with what was kept")
        check(BrewBag.merged(server: server, cached: [], outbox: [finished], finished: finished).filter { $0.id == "f1" }.count == 1,
              "in the outbox: counted once")
        check(!BrewBag.merged(server: server, cached: [], outbox: [], finished: finished).contains(finished),
              "gone up and not in the server's list (deleted there): doesn't count")
        check(BrewBag.merged(server: nil, cached: server, outbox: [], finished: nil) == server,
              "offline: what this device kept of the bag")
        // What's kept on the device: the newest per recipe and per method.
        let long = (0..<30).map { src("l\($0)", at: Double($0), temp: 90 + Double($0 % 3)) }
            + [src("m", recipe: nil, method: "immersion", at: 5, temp: 94)]
        let kept = BrewBag.kept(long)
        check(kept.map(\.id) == ["l29", "m"], "only what the rules read: \(kept.map(\.id))")
        for (recipeID, method) in [("r1", "pourover"), ("zz", "immersion")] {
            check(BrewBag(beanID: "A", brews: kept).temperature(recipeID: recipeID == "zz" ? nil : recipeID, recipeTempC: nil,
                                                                 method: method, own: nil)
                  == BrewBag(beanID: "A", brews: long).temperature(recipeID: recipeID == "zz" ? nil : recipeID,
                                                                    recipeTempC: nil, method: method, own: nil),
                  "the kept brews give the same answer (\(method))")
        }

        // Hand changes: a list that arrives later never overwrites them.
        let applied = BrewTargets(doseDg: 150, waterDg: 2500, waterTempC: 93)
        let fromBag = BrewTargets(doseDg: 150, waterDg: 2500, waterTempC: 92)
        check(BrewTargets.refreshed(current: applied, applied: applied, next: fromBag, busy: false, heatStarted: false)
              == fromBag, "nobody changed it: the bag's 92")
        var byHand = applied
        byHand.waterTempC = 94
        check(BrewTargets.refreshed(current: byHand, applied: applied, next: fromBag, busy: false, heatStarted: false)
              == nil, "changed by hand: kept")
        check(BrewTargets.refreshed(current: applied, applied: applied, next: fromBag, busy: true, heatStarted: false)
              == nil, "armed or running: never")
        check(BrewTargets.refreshed(current: applied, applied: applied, next: fromBag, busy: false, heatStarted: true)?
              .waterTempC == 93, "heating started here: the temperature stays")
    }
}
