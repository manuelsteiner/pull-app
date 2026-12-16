import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PullActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PullActivityAttributes.self) { context in
            PullActivityCard(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(PullActivityText.title(context)) } icon: { PullActivityMark(context: context, height: 18) }
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        PullActivityTimer(context: context, placeholder: "00:00")
                            .font(.headline.monospacedDigit())
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 2) {
                        PullActivityText.progress(context).font(.footnote.monospacedDigit())
                        if let step = PullActivityText.step(context) {
                            Text(step).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            } compactLeading: {
                PullActivityMark(context: context, height: 16, compact: true)
                    .accessibilityLabel(PullActivityText.title(context))
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "exclamationmark")
                        .accessibilityLabel("\(PullActivityText.title(context)) status unavailable")
                } else {
                    PullActivityTimer(context: context, placeholder: "00:00")
                        .font(.caption.monospacedDigit())
                }
            } minimal: {
                PullActivityMark(context: context, height: 16, compact: true)
                    .accessibilityLabel(context.isStale ? "\(PullActivityText.title(context)) status unavailable"
                                        : PullActivityText.title(context))
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

/// Crema for a shot, Straw for a brew (design/tokens.md, dark values: the
/// Lock Screen and the Dynamic Island are dark).
enum PullActivityColors {
    static let crema = Color(red: 0.79, green: 0.66, blue: 0.48)
    static let straw = Color(red: 0.839, green: 0.753, blue: 0.561)
}

/// The Lock Screen card, and the watch's Smart Stack (`.small`): the mode
/// glyph, the title, the weight against the target and the step, the
/// elapsed timer on the right. The timer is the system's own text, so it
/// keeps counting on the dimmed (Always On) screen without updates.
struct PullActivityCard: View {
    let context: ActivityViewContext<PullActivityAttributes>
    @Environment(\.activityFamily) private var family
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        switch family {
        case .small: small
        default: medium
        }
    }

    private var medium: some View {
        HStack(alignment: .center, spacing: 14) {
            PullActivityMark(context: context, height: 26)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(context.isStale ? "\(PullActivityText.title(context)) status unavailable" : PullActivityText.title(context))
                    .font(.subheadline.weight(.semibold))
                PullActivityText.progress(context).font(.callout.monospacedDigit())
                if let step = PullActivityText.step(context) {
                    Text(step).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !context.isStale {
                PullActivityTimer(context: context, placeholder: "00:00")
                    .font(.title2.monospacedDigit().weight(.medium))
            }
        }
        .foregroundStyle(dimmed ? .secondary : .primary)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    /// The watch: the timer big at the top with the glyph, the weight and
    /// the step under it, all leading-aligned (the Smart Stack's own layout).
    private var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 6) {
                PullActivityMark(context: context, height: 18)
                if context.isStale {
                    Text("Unavailable").font(.headline)
                } else {
                    PullActivityTimer(context: context, placeholder: "00:00", alignment: .leading)
                        .font(.title3.monospacedDigit().weight(.semibold))
                }
                Spacer(minLength: 0)
            }
            PullActivityText.progress(context)
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let step = PullActivityText.step(context) {
                Text(step).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

/// The elapsed time, counted by the system from the start. A hidden
/// placeholder gives it its width: the timer text alone asks for all the
/// room it is offered, and fixing its size collapsed it to nothing.
struct PullActivityTimer: View {
    let context: ActivityViewContext<PullActivityAttributes>
    let placeholder: String
    var alignment: Alignment = .trailing

    var body: some View {
        // A shot is over in seconds; a brew may take up to an hour.
        let start = min(context.attributes.startedAt, .now)
        let span: TimeInterval = context.attributes.isBrew ? 3600 : 90
        Text(placeholder)
            .hidden()
            .overlay(alignment: alignment) {
                Text(timerInterval: start...start.addingTimeInterval(span), countsDown: false, showsHours: false)
                    .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
            }
            .accessibilityElement()
            .accessibilityLabel("Elapsed time")
            .accessibilityValue(Text(timerInterval: start...start.addingTimeInterval(span), countsDown: false))
    }
}

struct PullActivityMark: View {
    let context: ActivityViewContext<PullActivityAttributes>
    let height: CGFloat
    var compact = false
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        if context.attributes.isBrew {
            BrewGlyph(outline: .primary, drop: context.isStale || dimmed ? .secondary : PullActivityColors.straw, height: height)
        } else if compact {
            Image(systemName: context.isStale ? "drop" : "drop.fill")
        } else {
            Image(systemName: "drop.fill")
                .font(.system(size: height * 0.8))
                .foregroundStyle(dimmed ? .secondary : PullActivityColors.crema)
                .accessibilityHidden(true)
        }
    }
}

enum PullActivityText {
    static func title(_ context: ActivityViewContext<PullActivityAttributes>) -> String {
        context.attributes.isBrew ? "Brew" : "Pull"
    }

    static func step(_ context: ActivityViewContext<PullActivityAttributes>) -> String? {
        guard context.attributes.isBrew, !context.isStale, let step = context.state.step, !step.isEmpty else { return nil }
        return step
    }

    static func progress(_ context: ActivityViewContext<PullActivityAttributes>) -> Text {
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
