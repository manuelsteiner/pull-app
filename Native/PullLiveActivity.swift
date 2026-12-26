#if os(iOS)
import ActivityKit
import UIKit

@MainActor
final class PullLiveActivity {
    private var activity: Activity<PullActivityAttributes>?
    private var lastUpdate = ContinuousClock.now
    private var update: Task<Void, Never>?
    private var checkedForOrphans = false
    /// A brew's updates: one in flight, a step's alert never lost.
    private var brewQueue = BrewActivityQueue<ActivityContent<PullActivityAttributes.ContentState>>()
    /// Whether the watch app buzzes the step itself (it's running and gets
    /// the mirror): then the step goes without the alert, so it buzzes once.
    var watchBuzzesSteps: () -> Bool = { WatchPairingLink.shared.watchAppReachable }
    /// The alert's sound: a short silent file. The phone's step sound stays
    /// with Settings ("Sound for brew steps", BrewCueHaptic).
    static let silentSound = "BrewStepSilence.caf"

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
        brewQueue.reset()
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
        brewQueue.reset()
        activity = try? Activity.request(attributes: attributes,
                                         content: brewContent(weight: nil, step: step), pushType: nil)
        lastUpdate = .now
    }

    /// At most every 2 s, or at once when the step changes or the scale is
    /// lost (`force`). A forced update or a step's `alert` never drops: it
    /// waits for the one in flight (BrewActivityQueue).
    func brewSample(weightDecigrams: Int?, step: String?, force: Bool = false, alert: BrewStepAlert? = nil) {
        guard let activity, activity.activityState == .active || activity.activityState == .stale else { return }
        let content = brewContent(weight: weightDecigrams, step: step)
        guard let send = brewQueue.offer(content, alert: alert, force: force,
                                         due: lastUpdate.duration(to: .now) >= .seconds(2)) else { return }
        sendBrew(send, to: activity)
    }

    private func sendBrew(_ send: BrewActivityQueue<ActivityContent<PullActivityAttributes.ContentState>>.Send,
                          to activity: Activity<PullActivityAttributes>) {
        lastUpdate = .now
        // Decided as it goes out: the watch app in front buzzes by itself.
        let alert = send.alert.flatMap { watchBuzzesSteps() ? nil : $0 }.map {
            AlertConfiguration(title: LocalizedStringResource(stringLiteral: $0.title),
                               body: LocalizedStringResource(stringLiteral: $0.body),
                               sound: .named(Self.silentSound))
        }
        let content = send.content
        update = Task { [weak self] in
            if let alert {
                await activity.update(content, alertConfiguration: alert)
            } else {
                await activity.update(content)
            }
            guard let self else { return }
            self.update = nil
            // The brew may have ended meanwhile (end resets the queue).
            guard self.activity?.id == activity.id, let next = self.brewQueue.finished() else { return }
            self.sendBrew(next, to: activity)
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
