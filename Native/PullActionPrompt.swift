enum PullActionPrompt {
    // The watch shows these in one caption line above the carousel dots, where
    // the screen's rounded corners leave little width: keep its texts short.
    #if os(watchOS)
    private static let noAutoStop = "Stop with the paddle"
    private static let manualStop = "Stop with the paddle"
    private static let noScaleStart = "Start with the paddle"
    private static let manualStart = "Start with the paddle"
    #else
    private static let noAutoStop = "No auto-stop: stop with the paddle"
    private static let manualStop = "Manual: stop with the paddle"
    private static let noScaleStart = "No scale: start with the paddle"
    private static let manualStart = "Manual is on: start with the paddle"
    #endif

    static func ready(subscribed: Bool, idle: Bool, blocked: Bool, scaleReady: Bool?,
                      manual: Bool?, target: Int?, canStart: Bool) -> String? {
        guard subscribed, idle, !blocked else { return nil }
        if scaleReady == false { return noAutoStop }
        guard scaleReady == true, let manual else { return nil }
        if manual { return manualStop }
        if canStart { return "Move paddle or hold to start" }
        return target == nil ? nil : "Move the paddle left to start"
    }

    static func startRefusal(_ code: UInt8) -> String {
        switch code {
        case 1: "The Stopper is busy, try again"
        case 2: "Move the paddle back first"
        case 3: noScaleStart
        case 4: manualStart
        default: "The Stopper refused to start"
        }
    }
}
