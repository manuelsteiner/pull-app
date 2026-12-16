#if os(iOS)
import ActivityKit
import UIKit

@MainActor
final class PullLiveActivity {
    private var activity: Activity<PullActivityAttributes>?
    private var lastUpdate = ContinuousClock.now
    private var update: Task<Void, Never>?
    private var checkedForOrphans = false

    #if DEBUG
    var debugDescription: String {
        "enabled \(ActivityAuthorizationInfo().areActivitiesEnabled), state \(UIApplication.shared.applicationState.rawValue), " +
            "activity \(activity.map { "\($0.activityState)" } ?? "none"), all \(Activity<PullActivityAttributes>.activities.count)"
    }
    #endif

    func removeOrphans() async {
        guard !checkedForOrphans else { return }
        checkedForOrphans = true
        for orphan in Activity<PullActivityAttributes>.activities where orphan.id != activity?.id {
            await orphan.end(nil, dismissalPolicy: .immediate)
        }
    }

    func begin(startedAt: Date, targetGrams: Int, sample: StopperSample?) {
        guard activity == nil, UIApplication.shared.applicationState == .active,
              UIDevice.current.userInterfaceIdiom == .phone,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = PullActivityAttributes(startedAt: startedAt, targetGrams: targetGrams)
        activity = try? Activity.request(attributes: attributes, content: content(sample), pushType: nil)
        lastUpdate = .now
    }

    func sample(_ sample: StopperSample) {
        guard let activity, update == nil, lastUpdate.duration(to: .now) >= .seconds(2),
              activity.activityState == .active || activity.activityState == .stale else { return }
        lastUpdate = .now
        let content = content(sample)
        update = Task { [weak self] in
            await activity.update(content)
            self?.update = nil
        }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        let update = self.update
        Task {
            await update?.value
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// A filter brew: the clock runs to 60 minutes, the water target and
    /// the recipe step show under it.
    func beginBrew(startedAt: Date, waterTargetGrams: Int?, brewer: String?, step: String?) {
        guard activity == nil, UIApplication.shared.applicationState == .active,
              UIDevice.current.userInterfaceIdiom == .phone,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = PullActivityAttributes(startedAt: startedAt, targetGrams: waterTargetGrams ?? 0,
                                                mode: "brew", brewer: brewer)
        activity = try? Activity.request(attributes: attributes,
                                         content: brewContent(weight: nil, step: step), pushType: nil)
        lastUpdate = .now
    }

    /// At most every 2 s, or at once when the step changes (`force`).
    func brewSample(weightDecigrams: Int?, step: String?, force: Bool = false) {
        guard let activity, update == nil, force || lastUpdate.duration(to: .now) >= .seconds(2),
              activity.activityState == .active || activity.activityState == .stale else { return }
        lastUpdate = .now
        let content = brewContent(weight: weightDecigrams, step: step)
        update = Task { [weak self] in
            await activity.update(content)
            self?.update = nil
        }
    }

    private func brewContent(weight: Int?, step: String?) -> ActivityContent<PullActivityAttributes.ContentState> {
        // Readings come every tenth of a second; a minute without one is a lost
        // scale. Without a scale the brew is a clock, which never goes stale.
        .init(state: .init(weightDecigrams: weight, step: step), staleDate: .now.addingTimeInterval(weight == nil ? 3600 : 60))
    }

    private func content(_ sample: StopperSample?) -> ActivityContent<PullActivityAttributes.ContentState> {
        .init(state: .init(weightDecigrams: sample.map { Int($0.weightDecigrams) }),
              staleDate: .now.addingTimeInterval(10))
    }
}
#endif
