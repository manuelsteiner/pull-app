import SwiftUI

struct PullPaddleClock: View {
    let presentation: PaddleShotPresentation
    let showsHint: Bool
    let dimmed: Bool
    let metricSize: CGFloat
    let settledPrompt: String?
    let seconds: (Date) -> Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hint = showsHint ? presentation.hint(at: .now) : nil
        let interval: TimeInterval = if dimmed { 1 }
            else if case .handoff = hint, !reduceMotion { 1.0 / 30 }
            else { 0.1 }
        TimelineView(.periodic(from: .now, by: interval)) { context in
            let hint = showsHint ? presentation.hint(at: .now) : nil
            let value = seconds(context.date).map { shotTime($0, digits: dimmed ? 0 : 1) } ?? "—"
            switch hint {
            case .keep(warm: true) where !reduceMotion:
                warmClock(value, motion: .holding)
            case .handoff(warm: true, let latch) where !reduceMotion:
                warmClock(value, motion: PaddleMotion(afterLatch: elapsed(since: latch)))
            case .keep:
                compactClock(value, instruction: "Keep the paddle left", angle: 35, released: false)
            case .handoff(_, let latch):
                compactClock(value, instruction: "Move the paddle back",
                             angle: reduceMotion ? -35 : PaddleMotion.swing(elapsed(since: latch)), released: true)
            case nil:
                VStack(spacing: 2) {
                    metric(value)
                    if let settledPrompt { Text(settledPrompt).font(.footnote).foregroundStyle(Palette.muted) }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func elapsed(since instant: ContinuousClock.Instant) -> Double {
        let duration = instant.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }

    private func metric(_ value: String, scale: Double = 1) -> some View {
        PullMetric(value: value, unit: "s", size: metricSize * scale)
    }

    private func warmClock(_ value: String, motion: PaddleMotion) -> some View {
        let paddleWidth = metricSize < 60 ? 67.0 : 96.0
        let paddleHeight = paddleWidth * 80 / 90
        return VStack(spacing: 0) {
            HubPaddle(angle: motion.angle)
                .frame(width: paddleWidth, height: paddleHeight)
                .scaleEffect(motion.paddleScale)
                .offset(y: motion.lift)
                .opacity(motion.opacity)
                .frame(height: paddleHeight * (1 - motion.clockGrowth), alignment: .top)
            metric(value, scale: 0.45 + 0.55 * motion.clockGrowth)
            if let instruction = motion.instruction {
                Text(instruction)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(motion.released ? Self.green : Palette.muted)
            } else if let settledPrompt {
                Text(settledPrompt).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    private func compactClock(_ value: String, instruction: String, angle: Double, released: Bool) -> some View {
        VStack(spacing: 2) {
            metric(value)
            HStack(spacing: 3) {
                HubPaddle(angle: angle).frame(width: 20, height: 18)
                Text(instruction).font(.footnote.weight(.medium))
            }
            .foregroundStyle(released ? Self.green : Palette.muted)
        }
    }

    private static let green = Color(red: 0.663, green: 0.788, blue: 0.643)
}

private struct PaddleMotion {
    let angle: Double
    let opacity: Double
    let lift: Double
    let paddleScale: Double
    let clockGrowth: Double
    let instruction: String?
    let released: Bool

    static let holding = Self(angle: 35, opacity: 1, lift: 0, paddleScale: 1,
                              clockGrowth: 0, instruction: "Keep the paddle left", released: false)

    init(afterLatch elapsed: Double) {
        let release = max(0, elapsed - 1.6)
        angle = Self.swing(elapsed)
        opacity = 1 - Self.ease(release / 0.6, x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)
        let liftProgress = Self.ease(release / 0.8, x1: 0.2, y1: 0.8, x2: 0.2, y2: 1)
        lift = -10 * liftProgress
        paddleScale = 1 - 0.15 * liftProgress
        clockGrowth = Self.ease(release / 0.9, x1: 0.2, y1: 0.8, x2: 0.2, y2: 1)
        instruction = elapsed < 1.6 ? "Move the paddle back" : nil
        released = true
    }

    private init(angle: Double, opacity: Double, lift: Double, paddleScale: Double,
                 clockGrowth: Double, instruction: String?, released: Bool) {
        self.angle = angle
        self.opacity = opacity
        self.lift = lift
        self.paddleScale = paddleScale
        self.clockGrowth = clockGrowth
        self.instruction = instruction
        self.released = released
    }

    static func swing(_ elapsed: Double) -> Double {
        35 - 70 * ease(elapsed / 0.7, x1: 0.2, y1: 1.4, x2: 0.5, y2: 1)
    }

    private static func ease(_ fraction: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        if fraction <= 0 { return 0 }
        if fraction >= 1 { return 1 }
        func bezier(_ t: Double, _ first: Double, _ second: Double) -> Double {
            let inverse = 1 - t
            return 3 * t * inverse * (inverse * first + t * second) + t * t * t
        }
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<14 {
            let t = (lower + upper) / 2
            if bezier(t, x1, x2) < fraction { lower = t } else { upper = t }
        }
        return bezier((lower + upper) / 2, y1, y2)
    }
}

/// Hub 90 × 80 outline. Rotate only the lever around the screw at (45, 16).
private struct HubPaddle: View {
    let angle: Double

    var body: some View {
        Canvas { canvas, size in
            let scale = min(size.width / 90, size.height / 80)
            var drawing = canvas
            drawing.translateBy(x: (size.width - 90 * scale) / 2, y: (size.height - 80 * scale) / 2)
            drawing.scaleBy(x: scale, y: scale)
            let stroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            let arc = Path { path in
                path.addArc(center: CGPoint(x: 45, y: 49.1 - sqrt(38 * 38 - 21.8 * 21.8)),
                            radius: 38, startAngle: .degrees(125), endAngle: .degrees(55), clockwise: true)
            }
            drawing.stroke(arc, with: .color(Palette.line),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 4]))
            let cap = Path(roundedRect: CGRect(x: 33, y: 5, width: 24, height: 15), cornerRadius: 3)
            drawing.stroke(cap, with: .color(Palette.line), style: stroke)
            let ribs = Path { path in
                for x in [38.5, 42.5, 47.5, 51.5] {
                    path.move(to: CGPoint(x: x, y: 8))
                    path.addLine(to: CGPoint(x: x, y: 17))
                }
            }
            drawing.stroke(ribs, with: .color(Palette.line), style: stroke)
            var lever = drawing
            lever.translateBy(x: 45, y: 16)
            lever.rotate(by: .degrees(angle))
            lever.translateBy(x: -45, y: -16)
            let outline = Path { path in
                path.move(to: CGPoint(x: 41, y: 11))
                path.addLine(to: CGPoint(x: 49, y: 11))
                path.addLine(to: CGPoint(x: 54.4, y: 43.6))
                path.addQuadCurve(to: CGPoint(x: 52, y: 47), control: CGPoint(x: 55, y: 47))
                path.addLine(to: CGPoint(x: 38, y: 47))
                path.addQuadCurve(to: CGPoint(x: 35.6, y: 43.6), control: CGPoint(x: 35, y: 47))
                path.closeSubpath()
            }
            lever.fill(outline, with: .color(Palette.background))
            lever.stroke(outline, with: .color(Palette.text), style: stroke)
            let chamfer = Path { path in
                path.move(to: CGPoint(x: 37, y: 40))
                path.addLine(to: CGPoint(x: 53, y: 40))
            }
            lever.stroke(chamfer, with: .color(Palette.muted), style: stroke)
            let screw = Path(ellipseIn: CGRect(x: 42.8, y: 13.8, width: 4.4, height: 4.4))
            drawing.fill(screw, with: .color(Palette.background))
            drawing.stroke(screw, with: .color(Palette.muted), style: stroke)
        }
        .accessibilityHidden(true)
    }
}
