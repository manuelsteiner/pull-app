import Foundation

// The bean page's dial-in (WebDialIn): decoding the stats reply, the axes
// as Pull Web's grind_chart draws them, and the tip and caption text.
// swiftc -parse-as-library Native/WebDialIn.swift scripts/check-dial-in.swift -o /tmp/check-dial-in
@main
struct CheckDialIn {
    static func point(_ grind: Double, _ ds: Int, drawdown: Int? = nil, text: String? = nil) -> WebDialIn.Point {
        let json = """
        {"id":"p\(grind)-\(ds)","at":1766300000,"grind":\(grind),"grind_text":"\(text ?? String(grind))",\
        "duration_ds":\(ds),"rating":null,"drawdown_ds":\(drawdown.map(String.init) ?? "null")}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try! decoder.decode(WebDialIn.Point.self, from: Data(json.utf8))
    }

    static func reply(_ json: String) -> WebBeanStatsReply {
        try! WebBeanStatsReply.decode(Data(json.utf8))
    }

    static func main() {
        // Decoding.
        let full = reply("""
        {"summary":{},"points":[],"dial_in":{"espresso":[
          {"label":"Niche Zero","shared":"","selected":false,"points":[
            {"id":"a","at":1766300000,"grind":12,"grind_text":"12","duration_ds":284,"rating":4,"drawdown_ds":null},
            {"id":"b","at":1766200000,"grind":12.5,"grind_text":"12.5","duration_ds":301,"rating":null,"drawdown_ds":null}]},
          {"label":"Orea Z1 MK2 · 4:6, Tetsu Kasuya","shared":"18 g in","selected":true,"points":[
            {"id":"c","at":1766100000,"grind":11,"grind_text":"11","duration_ds":265,"rating":null,"drawdown_ds":null}]}],
          "filter":[]}}
        """)
        guard let dial = full.dialIn else { preconditionFailure("dial_in decodes") }
        precondition(dial.espresso.count == 2 && dial.filter.isEmpty && !dial.isEmpty)
        precondition(dial.espresso[0].points[0].grindText == "12" && dial.espresso[0].points[0].durationDs == 284)
        precondition(dial.espresso[0].points[0].rating == 4 && dial.espresso[0].points[1].rating == nil)
        precondition(dial.espresso[0].points[0].date == Date(timeIntervalSince1970: 1766300000))
        precondition(reply(#"{"summary":{}}"#).dialIn == nil, "an older server: no dial_in, no card, no error")
        precondition(reply(#"{"dial_in":null}"#).dialIn == nil, "null dial_in")
        precondition(reply(#"{"dial_in":{"espresso":"x"}}"#).dialIn == nil, "a broken dial_in is nil, not an error")
        precondition(reply(#"{"dial_in":{}}"#).dialIn?.isEmpty == true, "missing lists are empty")
        precondition(reply(#"{"dial_in":{"espresso":[],"filter":[]}}"#).dialIn?.isEmpty == true)

        // Which setup shows.
        precondition(WebDialIn.current(dial.espresso, picked: nil)?.label == "Orea Z1 MK2 · 4:6, Tetsu Kasuya", "starts on selected")
        precondition(WebDialIn.current(dial.espresso, picked: "Niche Zero")?.label == "Niche Zero", "a pick wins")
        precondition(WebDialIn.current(dial.espresso, picked: "Gone")?.selected == true, "a pick that's gone falls back")
        precondition(WebDialIn.current([], picked: nil) == nil)

        // Espresso axes: 25.0–31.0 s; grind 11–12.5.
        let espresso = DialInAxes([point(11, 250), point(12, 284), point(12.5, 310)], filter: false)
        precondition(abs(espresso.grind.lowerBound - 10.5) < 1e-9 && abs(espresso.grind.upperBound - 13) < 1e-9, "\(espresso.grind)")
        precondition(espresso.grindStep == 1 && espresso.grindTicks == [11, 12, 13], "\(espresso.grindTicks)")
        precondition(espresso.time == 23...33, "\(espresso.time)")
        precondition(espresso.timeStep == 4 && espresso.timeTicks == [24, 28, 32], "\(espresso.timeTicks)")
        precondition(espresso.timeLabel(28) == "28" && espresso.grindLabel(12) == "12")

        // Narrow espresso times widen to at least 6 s.
        let narrow = DialInAxes([point(10, 280), point(10.2, 281)], filter: false)
        precondition(narrow.time == 24...33, "\(narrow.time)")
        precondition(narrow.timeStep == 3 && narrow.timeTicks == [24, 27, 30, 33], "\(narrow.timeTicks)")
        precondition(narrow.grindStep == 0.5 && narrow.grindTicks == [9.5, 10, 10.5], "\(narrow.grindTicks)")
        precondition(narrow.grindLabel(9.5) == "9.5")

        // Fine grinds on a 0.1 step don't drift past the last tick.
        let fine = DialInAxes([point(2.0, 300), point(2.1, 310), point(5.0, 290)], filter: false)
        precondition(fine.grindStep == 1, "\(fine.grindStep)")
        let tenth = DialInAxes.ticks(1.0...1.3, step: 0.1)
        precondition(tenth == [1.0, 1.1, 1.2, 1.3], "\(tenth)")

        // One dot alone: half a grind step either side, 6 s at least, ticks inside.
        let one = DialInAxes([point(14, 270)], filter: false)
        precondition(one.grind == 13.5...14.5 && one.grindStep == 0.5 && one.grindTicks == [13.5, 14, 14.5], "\(one.grindTicks)")
        precondition(one.time == 23...31 && !one.timeTicks.isEmpty, "\(one.time) \(one.timeTicks)")
        precondition(one.timeTicks.allSatisfy { one.time.contains($0) })
        let oneFilter = DialInAxes([point(22, 1950)], filter: true)
        precondition(oneFilter.time == 172.5...217.5 && oneFilter.timeStep == 15, "\(oneFilter.time)")
        precondition(oneFilter.timeTicks == [180, 195, 210], "\(oneFilter.timeTicks)")
        precondition(oneFilter.timeLabel(195) == "3:15" && oneFilter.timeLabel(45) == "45 s")

        // Filter axes: filter_range and filter_step.
        let filter = DialInAxes([point(20, 1800), point(22, 1950), point(24, 2400)], filter: true)
        precondition(filter.time == 175...245, "\(filter.time)")
        precondition(filter.timeStep == 30 && filter.timeTicks == [180, 210, 240], "\(filter.timeTicks)")
        precondition(DialInAxes.filterRange([10]) == 0...32.5, "never below zero")
        precondition(DialInAxes.filterStep(0...60) == 15 && DialInAxes.filterStep(0...61) == 30)
        precondition(DialInAxes.filterStep(0...240) == 60 && DialInAxes.filterStep(0...480) == 120)
        precondition(DialInAxes.filterStep(0...3000) == 300)

        // Text.
        precondition(DialInText.clock(1880) == "3:08" && DialInText.clock(410) == "41 s" && DialInText.clock(595) == "1:00")
        precondition(DialInText.tenths(284) == "28.4" && DialInText.tenths(300) == "30.0")
        precondition(DialInText.tip(point(12, 1880, drawdown: 410, text: "12"), filter: true, day: "Sunday")
                     == "Grind 12: 3:08, drawdown 41 s, Sunday")
        precondition(DialInText.tip(point(12, 1880, drawdown: 610, text: "12"), filter: true, day: "Sunday")
                     == "Grind 12: 3:08, drawdown 1:01, Sunday")
        precondition(DialInText.tip(point(12, 1880, text: "12"), filter: true, day: "Today") == "Grind 12: 3:08, Today")
        precondition(DialInText.tip(point(1.5, 284, text: "1.5"), filter: false, day: "Yesterday") == "Grind 1.5: 28.4 s, Yesterday")
        precondition(DialInText.count(1, filter: true) == "1 brew" && DialInText.count(7, filter: false) == "7 shots")
        precondition(DialInText.count(1, filter: false) == "1 shot" && DialInText.count(2, filter: true) == "2 brews")
        precondition(DialInText.summary(4, filter: true) == "Grind against brew time, 4 brews")
        precondition(DialInText.summary(1, filter: false) == "Grind against shot time, 1 shot")
        precondition(DialInText.context(dial.espresso[1], only: false) == "18 g in")
        precondition(DialInText.context(dial.espresso[0], only: false) == nil, "nothing shared: no ' · '")
        precondition(DialInText.context(dial.espresso[0], only: true) == "Niche Zero", "the only setup names itself")

        print("check-dial-in: ok")
    }
}
