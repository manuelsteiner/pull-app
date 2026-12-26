import Foundation

/// A pour over step's alert for the brew's Live Activity: on Apple Watch the
/// system shows `title` and `body` and buzzes, even when Pull isn't open
/// there (`Activity.update(_:alertConfiguration:)`).
struct BrewStepAlert: Equatable, Sendable {
    /// The step's index in the recipe: one alert per step.
    let step: Int
    /// The brew, as the method says ("Pour over").
    let title: String
    /// The step line ("Pour to 150 g").
    let body: String
}

/// The brew's Live Activity updates, one in flight at a time. While one is in
/// flight a forced update (a step, the scale lost or back) waits with the
/// newest content and goes out when the one in flight finishes; a routine
/// weight update is dropped as before, but refreshes a waiting one's content.
/// A step's alert waits too and is sent once: a later update in the same
/// wait keeps it, and a step that already alerted never alerts again.
struct BrewActivityQueue<Content> {
    struct Send {
        let content: Content
        let alert: BrewStepAlert?
    }

    private(set) var inFlight = false
    private(set) var waiting: Send?
    /// The last step that was given an alert (sent or waiting).
    private var alerted: Int?

    /// An update to send; `due`: the 2 s spacing for routine updates has
    /// passed. Returns what to send now, or nil (it waits, or is dropped).
    mutating func offer(_ content: Content, alert: BrewStepAlert? = nil, force: Bool, due: Bool) -> Send? {
        var alert = alert
        if let step = alert?.step {
            if step == alerted { alert = nil } else { alerted = step }
        }
        if inFlight {
            if force || alert != nil {
                waiting = Send(content: content, alert: alert ?? waiting?.alert)
            } else if let held = waiting {
                waiting = Send(content: content, alert: held.alert)
            }
            return nil
        }
        guard force || due || alert != nil else { return nil }
        inFlight = true
        return Send(content: content, alert: alert)
    }

    /// The update in flight finished: what waited, to send now.
    mutating func finished() -> Send? {
        guard let next = waiting else {
            inFlight = false
            return nil
        }
        waiting = nil
        return next
    }

    /// The brew ended: nothing more goes out.
    mutating func reset() {
        inFlight = false
        waiting = nil
        alerted = nil
    }
}
