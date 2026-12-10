#if os(iOS)
import ActivityKit
import Foundation

struct PullActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var weightDecigrams: Int?
    }

    let startedAt: Date
    let targetGrams: Int
}
#endif
