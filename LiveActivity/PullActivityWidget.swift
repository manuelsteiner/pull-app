import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PullActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PullActivityAttributes.self) { context in
            HStack(spacing: 10) {
                Image(systemName: "drop.fill")
                    .foregroundStyle(Color(red: 0.79, green: 0.66, blue: 0.48))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.isStale ? "Pull status unavailable" : "Pull")
                        .font(.subheadline.weight(.semibold))
                    progress(context).font(.caption.monospacedDigit())
                }
                Spacer(minLength: 0)
                if !context.isStale { elapsed(context).font(.title3.monospacedDigit()) }
            }
            .padding(12)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Pull", systemImage: "drop.fill")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale { elapsed(context).font(.headline.monospacedDigit()) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    progress(context).font(.footnote.monospacedDigit())
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "drop" : "drop.fill")
                    .accessibilityLabel("Pull")
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "exclamationmark").accessibilityLabel("Pull status unavailable")
                } else {
                    elapsed(context).font(.caption.monospacedDigit()).frame(width: 38)
                }
            } minimal: {
                Image(systemName: context.isStale ? "drop" : "drop.fill")
                    .accessibilityLabel(context.isStale ? "Pull status unavailable" : "Pull")
            }
        }
        .supplementalActivityFamilies([.small])
    }

    private func elapsed(_ context: ActivityViewContext<PullActivityAttributes>) -> some View {
        Text(timerInterval: context.attributes.startedAt...context.attributes.startedAt.addingTimeInterval(90),
             countsDown: false, showsHours: false)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("Elapsed time")
    }

    private func progress(_ context: ActivityViewContext<PullActivityAttributes>) -> Text {
        if context.isStale { return Text("Waiting for shot data") }
        let goal = context.attributes.targetGrams
        guard let weight = context.state.weightDecigrams else { return Text("Target \(goal) g") }
        return Text("\(Double(weight) / 10, format: .number.precision(.fractionLength(1))) / \(goal) g")
    }
}
