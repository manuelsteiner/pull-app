import SwiftUI

/// A brew's poured water over time: the weight line in the accent, the flow
/// (g/s, smoothed over ±1 s like the brew page's `curve::flow_series`) as a
/// thinner, fainter accent line on its own scale, pours shaded behind,
/// taps (bloom, first drip, press, drawdown) as hairlines.
/// The time axis is to scale: minutes under the strip. Used live (growing),
/// on the done screen (revealed from the left) and on the brew page.
struct BrewCurveStrip: View {
    let samples: [BrewSample]
    var pours: [BrewPour] = []
    var marks: [BrewMark] = []
    /// The axis end, 0.1 s; at least the last sample.
    let endDs: Int
    var reveal: Double = 1
    var weightStroke: CGFloat = 2
    var showsAxis = true
    /// A dot at the newest reading (live).
    var head = false
    /// The water target as a dim line (live).
    var targetDg: Int? = nil
    var showsFlow = true
    var flowStroke: CGFloat = 1.25
    @Environment(\.pullAccent) private var accent

    var body: some View {
        VStack(spacing: 3) {
            Canvas { context, size in
                let inset: CGFloat = head ? 3 : 1
                let box = CGRect(x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset)
                let end = Double(max(endDs, samples.last?.t ?? 0, 10))
                let top = Double(max(samples.map(\.w).max() ?? 0, targetDg ?? 0, 10))
                func x(_ t: Int) -> CGFloat { box.minX + box.width * min(max(Double(t) / end, 0), 1) }
                func y(_ w: Int) -> CGFloat { box.maxY - box.height * min(max(Double(w) / top, 0), 1) }
                var clipped = context
                clipped.clip(to: Path(CGRect(x: 0, y: 0, width: reveal < 1 ? box.minX + box.width * reveal : size.width,
                                             height: size.height)))
                for pour in pours {
                    let rect = CGRect(x: x(pour.startDs), y: 0, width: max(1, x(pour.endDs) - x(pour.startDs)), height: size.height)
                    clipped.fill(Path(rect), with: .color(accent.opacity(0.14)))
                }
                if let targetDg {
                    var line = Path()
                    line.move(to: CGPoint(x: box.minX, y: y(targetDg)))
                    line.addLine(to: CGPoint(x: box.maxX, y: y(targetDg)))
                    context.stroke(line, with: .color(Palette.dim), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                }
                for mark in marks {
                    var line = Path()
                    line.move(to: CGPoint(x: x(mark.t), y: 0))
                    line.addLine(to: CGPoint(x: x(mark.t), y: size.height))
                    clipped.stroke(line, with: .color(Palette.muted), style: StrokeStyle(lineWidth: 1, dash: [1, 2]))
                }
                if showsFlow {
                    let flow = BrewFacts.flow(samples)
                    // Its own scale: at least 4 g/s high, so a slow drip stays low.
                    let peak = max(flow.map(\.rate).max() ?? 0, 4)
                    let line = flow.map { CGPoint(x: x($0.t), y: box.maxY - box.height * min(max($0.rate, 0) / peak, 1)) }
                    if line.count > 1 {
                        clipped.stroke(Path { $0.addLines(line) }, with: .color(accent.opacity(0.55)),
                                       style: StrokeStyle(lineWidth: flowStroke, lineCap: .round, lineJoin: .round))
                    }
                }
                let points = samples.map { CGPoint(x: x($0.t), y: y($0.w)) }
                if points.count > 1 {
                    clipped.stroke(Path { $0.addLines(points) }, with: .color(accent),
                                   style: StrokeStyle(lineWidth: weightStroke, lineCap: .round, lineJoin: .round))
                }
                if head, let last = points.last {
                    context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(accent))
                }
            }
            if showsAxis { axis }
        }
        .accessibilityElement()
        .accessibilityLabel(showsFlow ? "Poured water and flow over time" : "Poured water over time")
        .accessibilityValue(samples.last.map { "\(brewWater($0.w)) grams at \(brewClock($0.t))" } ?? "No readings")
    }

    /// 0:00 at the left, the end at the right, a tick at each minute between.
    private var axis: some View {
        let end = max(endDs, samples.last?.t ?? 0, 10)
        return Canvas { context, size in
            let minutes = end / 600
            let step = minutes > 8 ? 2 : 1
            for m in stride(from: step, through: minutes, by: step) where m * 600 < end - 150 {
                let x = size.width * Double(m * 600) / Double(end)
                context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: 3)), with: .color(Palette.dim))
            }
        }
        .frame(height: 3)
        .overlay(alignment: .top) {
            HStack {
                Text("0:00")
                Spacer()
                Text(brewClock(end))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Palette.dim)
            .padding(.top, 5)
        }
        .padding(.bottom, 14)
    }
}

/// Pour rate in g/s over time, pours shaded: the brew page's second chart.
struct BrewRateStrip: View {
    let rates: [(seconds: Double, rate: Double)]
    var pours: [BrewPour] = []
    let endDs: Int
    @Environment(\.pullAccent) private var accent

    var body: some View {
        Canvas { context, size in
            let end = Double(max(endDs, 10)) / 10
            let top = max(rates.map(\.rate).max() ?? 0, 2)
            func x(_ s: Double) -> CGFloat { size.width * min(max(s / end, 0), 1) }
            for pour in pours {
                let rect = CGRect(x: x(Double(pour.startDs) / 10), y: 0,
                                  width: max(1, x(Double(pour.endDs) / 10) - x(Double(pour.startDs) / 10)), height: size.height)
                context.fill(Path(rect), with: .color(accent.opacity(0.14)))
            }
            let points = rates.map { CGPoint(x: x($0.seconds), y: size.height - size.height * min(max($0.rate, 0) / top, 1)) }
            if points.count > 1 {
                context.stroke(Path { $0.addLines(points) }, with: .color(Palette.muted),
                               style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityLabel("Pour rate over time")
    }
}
