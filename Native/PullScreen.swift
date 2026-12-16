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
    /// Brew mode's running accent, where Pull uses crema (design/tokens.md).
    static let straw = srgb(0xD6C08F)
    static let line = srgb(0x2E2D2B)
    static let watchControl = srgb(0x8F603A)
    static let watchStopHold = srgb(0xD9574A).opacity(0.30)
    #else
    static let background = Color("Background")
    static let text = Color("Ink")
    static let muted = Color("Muted")
    static let crema = Color("Crema")
    /// Brew mode's running accent, where Pull uses crema (design/tokens.md).
    static let straw = Color("Straw")
    static let line = Color("Hairline")
    #endif
    /// Confirmed by the other side: saved on the server (design/tokens.md).
    static let green = srgb(dark: 0xA9C9A4, light: 0x4C7547)
    /// Notes you can skip: "Syncs when the server is back".
    static let dim = srgb(dark: 0x5F5C57, light: 0x8F897F)
    /// The empty countdown drop under its outline.
    static let track = srgb(dark: 0x1F1E1D, light: 0xE6E1D7)
    /// Problems only (design/tokens.md).
    static let amber = srgb(dark: 0xE3A65B, light: 0xA85F16)
    /// Raised surfaces: the cards on detail pages (design/tokens.md, Pull Web `--card`).
    static let card = srgb(dark: 0x141413, light: 0xFFFDF8)
    static let cardBorder = srgb(dark: 0x2A2927, light: 0xE3DDD2)
    /// Between rows inside a card (Pull Web `--divider`).
    static let divider = srgb(dark: 0x24231F, light: 0xECE7DE)
    /// A bag in its espresso window (Pull Web `--dot-green`).
    static let dotGreen = srgb(dark: 0x4FA846, light: 0x2F6B28)
    /// A bag in the freezer: an empty dot (Pull Web `--dot-inactive`).
    static let dotInactive = srgb(dark: 0x3A3936, light: 0xD2CCC1)

    private static func srgb(_ hex: Int) -> Color {
        Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }

    private static func srgb(dark: Int, light: Int) -> Color {
        #if os(watchOS)
        srgb(dark)
        #else
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(srgb(dark)) : UIColor(srgb(light)) })
        #endif
    }
}

extension EnvironmentValues {
    /// The running accent: crema in Pull, straw in Brew. The hold fill and
    /// every "running" mark read it (design/README.md "Modes").
    @Entry var pullAccent: Color = Palette.crema
    /// The hold fill's opacity, full screen on the watch and in the pill:
    /// Pull's Crema at 30 % and 22 %. Brew's lighter Straw is laid thinner
    /// so the text on it keeps Pull's contrast (BrewControls).
    @Entry var pullHoldFill: (fullScreen: Double, pill: Double) = (0.30, 0.22)
}

extension PullMode {
    var accent: Color { self == .pull ? Palette.crema : Palette.straw }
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
