enum PullActionPrompt {
    static func ready(subscribed: Bool, idle: Bool, blocked: Bool, scaleReady: Bool?,
                      manual: Bool?, target: Int?, canStart: Bool) -> String? {
        guard subscribed, idle, !blocked else { return nil }
        if scaleReady == false { return "No auto-stop: stop with the paddle" }
        guard scaleReady == true, let manual else { return nil }
        if manual { return "Manual: stop with the paddle" }
        if canStart { return "Move paddle or hold to start" }
        return target == nil ? nil : "Move the paddle left to start"
    }

    static func startRefusal(_ code: UInt8) -> String {
        switch code {
        case 1: "The Stopper is busy, try again"
        case 2: "Move the paddle back first"
        case 3: "No scale: start with the paddle"
        case 4: "Manual is on: start with the paddle"
        default: "The Stopper refused to start"
        }
    }
}
