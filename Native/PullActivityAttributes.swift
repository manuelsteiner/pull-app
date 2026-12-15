#if os(iOS)
import ActivityKit
import Foundation

/// One Live Activity for a running shot or brew. The brew fields are
/// optional, so a shot's activity encodes as it always did.
struct PullActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var weightDecigrams: Int?
        /// Brew: the recipe step due now ("Pour to 150 g").
        var step: String?
    }

    let startedAt: Date
    /// Pull: the shot's target. Brew: the water target, or 0.
    let targetGrams: Int
    /// nil or "pull" for a shot, "brew" for a filter brew.
    var mode: String?
    var brewer: String?

    var isBrew: Bool { mode == "brew" }
}
#endif
