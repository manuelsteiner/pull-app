import SwiftUI
#if os(watchOS)
import WatchKit
#endif

enum Palette {
    #if os(watchOS)
    static let background = Color.black
    static let text = srgb(0xF2EEE7)
    static let muted = srgb(0x8C877F)
    static let crema = srgb(0xC9A97A)
    static let line = srgb(0x2E2D2B)
    static let watchControl = srgb(0x8F603A)
    static let watchStartHold = crema.opacity(0.30)
    static let watchStopHold = srgb(0xD9574A).opacity(0.30)
    #else
    static let background = Color("Background")
    static let text = Color("Ink")
    static let muted = Color("Muted")
    static let crema = Color("Crema")
    static let line = Color("Hairline")
    #endif

    #if os(watchOS)
    private static func srgb(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }
    #endif
}

#if os(watchOS)
struct WatchActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isEnabled ? Palette.text : Palette.muted)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .frame(maxWidth: .infinity)
            .background(Palette.line.opacity(configuration.isPressed ? 0.65 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}
#endif


struct PullMetric: View {
    let value: String
    let unit: String
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value)
                .font(.system(size: size).monospacedDigit())
                .tracking(-size * 0.02)
            Text(unit).font(.system(size: size * 0.32))
                .foregroundStyle(Palette.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unit == "g" ? "\(value) grams" : "\(value) seconds")
    }
}

func shotTime(_ seconds: Double, digits: Int = 1) -> String {
    seconds.formatted(.number.precision(.fractionLength(digits)))
}

enum ShotSaveCheck {
    case local, server
}

struct PullFinishedShot<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let duration: Int?
    let yield: String
    let status: String
    var saveCheck: ShotSaveCheck? = nil
    let trend: ShotTrend?
    let metricSize: CGFloat
    let plotSize: CGSize
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 5) {
            Spacer(minLength: 0)
            PullMetric(value: duration.map { shotTime(Double($0) / 10) } ?? "—", unit: "s", size: metricSize)
            Text(yield).lineLimit(2)
            HStack(spacing: 6) {
                if let saveCheck {
                    Path { path in
                        path.move(to: CGPoint(x: 3, y: 8.5))
                        path.addLine(to: CGPoint(x: 6.5, y: 12))
                        path.addLine(to: CGPoint(x: 13, y: 4.5))
                    }
                    .stroke(checkColor(saveCheck), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                }
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(saveCheck.map(checkColor) ?? Palette.muted)
                    .lineLimit(2)
            }
            if let trend {
                ShotCurve(segments: [trend.weight], label: "Shot weight and flow trend",
                          flow: [trend.flow.map { ShotFlowSample(seconds: $0.seconds, gramsPerSecond: $0.grams) }],
                          solidFlow: true)
                    .frame(maxWidth: plotSize.width)
                    .frame(height: plotSize.height)
                    .padding(.top, 5)
            }
            Spacer(minLength: 0)
            actions()
        }
        .font(.footnote)
        .padding(.bottom, 7)
    }

    private func checkColor(_ check: ShotSaveCheck) -> Color {
        switch check {
        case .local: Palette.muted
        case .server:
            colorScheme == .dark
                ? Color(red: 169.0 / 255, green: 201.0 / 255, blue: 164.0 / 255)
                : Color(red: 0.30, green: 0.43, blue: 0.28)
        }
    }
}

struct ShotFlowSample {
    let seconds: Double
    let gramsPerSecond: Double
}

struct ShotCurve: View {
    let segments: [[ShotSample]]
    let label: String
    let flow: [[ShotFlowSample]]
    let solidFlow: Bool

    init(samples: [ShotSample]) {
        self.init(segments: [samples], label: "Simulated weight curve")
    }

    init(segments: [[ShotSample]], label: String, flow: [[ShotFlowSample]] = [], solidFlow: Bool = false) {
        self.segments = segments
        self.label = label
        self.flow = flow
        self.solidFlow = solidFlow
    }

    var body: some View {
        Canvas { context, size in
            guard let end = segments.last?.last?.seconds else { return }
            let duration = max(end, 0.1)
            let flowPoints = flow.map { $0.map { ShotSample(seconds: $0.seconds, grams: $0.gramsPerSecond) } }
            draw(flowPoints, context: context, size: size, duration: duration, color: Palette.muted, dash: solidFlow ? [] : [4, 3])
            draw(segments, context: context, size: size, duration: duration, color: Palette.crema, dash: [])
        }
        .accessibilityLabel(label)
    }

    private func draw(_ traces: [[ShotSample]], context: GraphicsContext, size: CGSize,
                      duration: Double, color: Color, dash: [CGFloat]) {
        let values = traces.flatMap { $0.map(\.grams) }
        let low = min(values.min() ?? 0, 0)
        let maximum = values.max() ?? 0
        let high = solidFlow && maximum > low ? maximum : max(maximum, low + 0.5)
        for trace in traces {
            let points = trace.map { sample in
                CGPoint(x: 2 + max(0, size.width - 4) * sample.seconds / duration,
                        y: 2 + max(0, size.height - 4) * (high - sample.grams) / (high - low))
            }
            guard let first = points.first else { continue }
            if points.count == 1 {
                context.fill(Path(ellipseIn: CGRect(x: first.x - 1.5, y: first.y - 1.5, width: 3, height: 3)),
                             with: .color(color))
            } else {
                var path = Path()
                path.addLines(points)
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dash))
            }
        }
    }

    // Least-squares slope over the last 0.8 seconds of each contiguous trace.
    // Wait for enough time to pass before estimating flow after a packet gap.
    static func smoothedFlow(for segments: [[ShotSample]]) -> [[ShotFlowSample]] {
        segments.map { segment in
            var start = segment.startIndex
            return segment.indices.compactMap { end in
                let time = segment[end].seconds
                while segment[start].seconds < time - 0.8 { start += 1 }
                let window = segment[start...end]
                guard window.count >= 3, time - segment[start].seconds >= 0.25 else { return nil }
                let count = Double(window.count)
                let meanTime = window.reduce(0.0) { $0 + ($1.seconds - time) } / count
                let meanWeight = window.reduce(0.0) { $0 + $1.grams } / count
                var covariance = 0.0
                var variance = 0.0
                for sample in window {
                    let dt = sample.seconds - time - meanTime
                    covariance += dt * (sample.grams - meanWeight)
                    variance += dt * dt
                }
                guard variance > 0 else { return nil }
                return ShotFlowSample(seconds: time, gramsPerSecond: covariance / variance)
            }
        }
    }
}
