import Foundation

// The brew's Live Activity updates (BrewActivityQueue): one in flight, a
// forced update waits with the newest content, a step's alert is never lost
// and is sent once per step; routine weight updates still drop.
// swiftc -parse-as-library Native/BrewActivityQueue.swift scripts/check-brew-step-alerts.swift -o /tmp/check-brew-step-alerts
@main
struct CheckBrewStepAlerts {
    static func alert(_ step: Int, _ body: String = "Pour to 150 g") -> BrewStepAlert {
        BrewStepAlert(step: step, title: "Pour over", body: body)
    }

    static func main() {
        var checks = 0
        func check(_ condition: Bool, _ what: String) {
            precondition(condition, what)
            checks += 1
        }

        // Routine updates: every 2 s, dropped while one is in flight.
        var q = BrewActivityQueue<String>()
        check(q.offer("w1", force: false, due: false) == nil, "too soon: dropped")
        let first = q.offer("w1", force: false, due: true)
        check(first?.content == "w1" && first?.alert == nil && q.inFlight, "due: sent")
        check(q.offer("w2", force: false, due: true) == nil && q.waiting == nil, "in flight: a routine update drops")
        check(q.finished() == nil && !q.inFlight, "nothing waited")

        // A step while one is in flight: it waits, then goes with its alert.
        _ = q.offer("w3", force: false, due: true)
        check(q.offer("step1", alert: alert(1), force: true, due: false) == nil, "in flight: the step waits")
        check(q.waiting?.alert == alert(1), "with its alert")
        check(q.offer("w4", force: false, due: true) == nil, "a weight update while it waits")
        check(q.waiting?.content == "w4" && q.waiting?.alert == alert(1), "refreshes the content, keeps the alert")
        let late = q.finished()
        check(late?.content == "w4" && late?.alert == alert(1) && q.inFlight, "sent when the one in flight finished")
        check(q.finished() == nil && !q.inFlight, "then idle")

        // One alert per step: offering the same step again sends no alert.
        let again = q.offer("step1 again", alert: alert(1), force: true, due: false)
        check(again != nil && again?.alert == nil, "the same step: no second alert")
        _ = q.finished()

        // A step when nothing is in flight goes at once, even within 2 s.
        let now = q.offer("step2", alert: alert(2, "Pour to 250 g"), force: true, due: false)
        check(now?.alert?.step == 2 && now?.alert?.body == "Pour to 250 g", "at once with the alert")

        // Scale lost right after the step, while the step is in flight: no alert.
        check(q.offer("Scale lost", force: true, due: false) == nil && q.waiting?.alert == nil, "waits, no alert")
        let lost = q.finished()
        check(lost?.content == "Scale lost" && lost?.alert == nil, "the scale update carries no alert")
        _ = q.finished()

        // A step waiting, then the scale lost before it went out: the newest
        // content goes, and the step's alert with it.
        _ = q.offer("w5", force: false, due: true)
        _ = q.offer("step3", alert: alert(3, "Pour to 350 g"), force: true, due: false)
        _ = q.offer("Scale lost", force: true, due: false)
        let both = q.finished()
        check(both?.content == "Scale lost" && both?.alert?.step == 3, "the alert isn't lost behind a newer update")
        _ = q.finished()

        // Counting over a brew: every step alerts exactly once, however the
        // updates interleave.
        var brew = BrewActivityQueue<Int>()
        var sent: [Int] = []
        var inFlight = false
        func deliver(_ send: BrewActivityQueue<Int>.Send?) {
            guard let send else { return }
            inFlight = true
            if let a = send.alert { sent.append(a.step) }
        }
        for tick in 0..<400 {
            let step = tick / 40 + 1
            if tick % 40 == 0 { deliver(brew.offer(tick, alert: alert(step), force: true, due: false)) }
            if tick % 40 == 1 { deliver(brew.offer(tick, alert: alert(step), force: true, due: false)) } // repeated
            deliver(brew.offer(tick, force: false, due: tick % 8 == 0))
            if tick % 3 == 2, inFlight {
                inFlight = false
                deliver(brew.finished())
            }
        }
        if inFlight { deliver(brew.finished()) }
        check(sent == Array(1...10), "one alert per step, in order: \(sent)")

        // The brew ends: what waited is dropped (no alert for the end).
        _ = brew.offer(1, force: false, due: true)
        _ = brew.offer(2, alert: alert(99), force: true, due: false)
        brew.reset()
        check(brew.finished() == nil && !brew.inFlight && brew.waiting == nil, "nothing after the end")
        check(brew.offer(3, alert: alert(1), force: true, due: false)?.alert?.step == 1, "a new brew starts fresh")

        print("check-brew-step-alerts: \(checks) checks pass")
    }
}
