import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PullActivityWidget: Widget {
    /// Crema for a shot, Straw for a brew (design/tokens.md, dark values:
    /// the Lock Screen and the Dynamic Island are dark).
    private static let crema = Color(red: 0.79, green: 0.66, blue: 0.48)
    private static let straw = Color(red: 0.839, green: 0.753, blue: 0.561)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PullActivityAttributes.self) { context in
            HStack(spacing: 10) {
                mark(context, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.isStale ? "\(title(context)) status unavailable" : title(context))
                        .font(.subheadline.weight(.semibold))
                    progress(context).font(.caption.monospacedDigit())
                    if let step = step(context) {
                        Text(step).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if !context.isStale { elapsed(context).font(.title3.monospacedDigit()) }
            }
            .padding(12)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(title(context)) } icon: { mark(context, height: 18) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale { elapsed(context).font(.headline.monospacedDigit()) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 2) {
                        progress(context).font(.footnote.monospacedDigit())
                        if let step = step(context) {
                            Text(step).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } compactLeading: {
                compactMark(context).accessibilityLabel(title(context))
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "exclamationmark").accessibilityLabel("\(title(context)) status unavailable")
                } else {
                    elapsed(context).font(.caption.monospacedDigit()).frame(width: 38)
                }
            } minimal: {
                compactMark(context)
                    .accessibilityLabel(context.isStale ? "\(title(context)) status unavailable" : title(context))
            }
        }
        .supplementalActivityFamilies([.small])
    }

    private func title(_ context: ActivityViewContext<PullActivityAttributes>) -> String {
        context.attributes.isBrew ? "Brew" : "Pull"
    }

    private func step(_ context: ActivityViewContext<PullActivityAttributes>) -> String? {
        guard context.attributes.isBrew, !context.isStale, let step = context.state.step, !step.isEmpty else { return nil }
        return step
    }

    @ViewBuilder
    private func mark(_ context: ActivityViewContext<PullActivityAttributes>, height: CGFloat) -> some View {
        if context.attributes.isBrew {
            BrewGlyph(outline: .primary, drop: Self.straw, height: height)
        } else {
            Image(systemName: "drop.fill").foregroundStyle(Self.crema).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func compactMark(_ context: ActivityViewContext<PullActivityAttributes>) -> some View {
        if context.attributes.isBrew {
            BrewGlyph(outline: .primary, drop: context.isStale ? .secondary : Self.straw, height: 16)
        } else {
            Image(systemName: context.isStale ? "drop" : "drop.fill")
        }
    }

    private func elapsed(_ context: ActivityViewContext<PullActivityAttributes>) -> some View {
        // A shot is over in seconds; a brew may take up to an hour.
        let span: TimeInterval = context.attributes.isBrew ? 3600 : 90
        return Text(timerInterval: context.attributes.startedAt...context.attributes.startedAt.addingTimeInterval(span),
                    countsDown: false, showsHours: false)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("Elapsed time")
    }

    private func progress(_ context: ActivityViewContext<PullActivityAttributes>) -> Text {
        if context.isStale { return Text(context.attributes.isBrew ? "Waiting for the scale" : "Waiting for shot data") }
        let goal = context.attributes.targetGrams
        if context.attributes.isBrew {
            let water = goal > 0 ? " / \(goal) g" : " g"
            guard let weight = context.state.weightDecigrams else {
                return Text(goal > 0 ? "\(goal) g water" : context.attributes.brewer ?? "Brewing")
            }
            return Text("\(Double(weight) / 10, format: .number.precision(.fractionLength(1)))\(water)")
        }
        guard let weight = context.state.weightDecigrams else { return Text("Target \(goal) g") }
        return Text("\(Double(weight) / 10, format: .number.precision(.fractionLength(1))) / \(goal) g")
    }
}
