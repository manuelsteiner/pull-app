import SwiftUI

enum ShotSaveCheck {
    case local, server
}

/// The saved row under the details: check, text, and the dim sub line.
struct PullDoneStatus: Equatable {
    var check: ShotSaveCheck?
    var text: String
    var sub: String? = nil
}

/// The done screen, as the hub draws it (`pull-hub/ui/src/screens/done.rs`;
/// design/components.md "Done screen", design/motion.md "Done screen"): the
/// time lifts from where the clock stopped, the details, saved row and sub
/// line rise in, the check draws in, the pull curve draws in from the left at
/// the shot's own pace, and the countdown drop drains to the ready screen.
struct PullFinishedShot<Actions: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let duration: Int?
    /// "36.2 g"; empty without a yield.
    let details: String
    /// The bean, on its own line under the details.
    var bean: String? = nil
    let status: PullDoneStatus
    let trend: ShotTrend?
    /// The bag's previous shot (0.1 s): late in the countdown the time turns
    /// into the difference to it. nil: nothing to compare.
    var previous: Int? = nil
    let metricSize: CGFloat
    /// Counts down to the ready screen (`back` is called by the logic at the end).
    let countsDown: Bool
    /// When the screen first appeared. The caller owns it, so the animation
    /// and the countdown that goes back to Pull run on one clock, even when
    /// the shot time arrives late over Bluetooth (wrist down) and the screen
    /// redraws with it.
    let shownAt: Date
    /// The watch's dimmed (always on) screen: everything stays where it is,
    /// settled and muted, without the countdown drop, which wouldn't move.
    var dimmed = false
    let back: () -> Void
    @ViewBuilder let actions: () -> Actions

    @State private var settled = false
    /// The drop has unwound: set by a state change rather than left to the
    /// next animation frame, so its empty frame is drawn before the screen
    /// goes back to Pull even when the watch skips frames.
    @State private var drained = false
    /// Seen dimmed: what drew in stays drawn when the wrist comes up.
    @State private var wasDimmed = false
    /// The difference, when the previous shot was known before the morph
    /// (the hub has it at once; one arriving later is not slid in).
    @State private var difference: Int?

    var body: some View {
        Group {
            if dimmed {
                // The dimmed screen redraws only when told: once more when the
                // time turns into the difference (a cut, as it can't fade).
                TimelineView(.explicit([shownAt, shownAt.addingTimeInterval(Done.morphAt)])) { timeline in
                    content(Done.end + 1, clock: settled ? Done.end + 1 : timeline.date.timeIntervalSince(shownAt))
                }
            } else {
                TimelineView(.animation(minimumInterval: nil, paused: settled)) { timeline in
                    let t = settled ? Done.end + 1 : timeline.date.timeIntervalSince(shownAt)
                    content(wasDimmed ? Done.end + 1 : t, clock: t)
                }
            }
        }
        .onChange(of: dimmed, initial: true) { _, now in if now { wasDimmed = true } }
        .onAppear { takePrevious(previous) }
        .onChange(of: previous) { _, previous in takePrevious(previous) }
        .onChange(of: duration) { _, _ in takePrevious(previous) }
        .task(id: shownAt) {
            settled = false
            drained = false
            do {
                let empty = Done.outlineEnd - Date.now.timeIntervalSince(shownAt)
                if empty > 0 { try await Task.sleep(for: .seconds(empty)) }
                drained = true
                let left = Done.end + 0.2 - Date.now.timeIntervalSince(shownAt)
                if left > 0 { try await Task.sleep(for: .seconds(left)) }
            } catch { return }
            settled = true
        }
        .accessibilityElement(children: .contain)
    }

    /// `t` drives the draw-in (settled once seen dimmed); `clock` is the time
    /// since the screen appeared, which the drop drains on and the time turns
    /// into the difference on (on the dimmed screen, the last redraw's time).
    private func content(_ t: Double, clock: Double) -> some View {
        GeometryReader { geo in
            let mid = geo.size.height / 2
            // The bean's line moves the block up by its height, so the strip
            // stays where the live curve was.
            let beanLine = beanShown ? Done.detailsLine : 0
            let up = (trend == nil ? 0 : Done.textUp) + beanLine
            let lift = ((trend == nil ? Done.lift : Done.liftWithCurve) + beanLine) *
                (reduceMotion ? 1 : Done.standard.at(t, from: 0.15, over: 0.8))
            ZStack(alignment: .top) {
                let morph = difference.map { _ in Done.morph(dimmed ? (clock < Done.morphAt ? 0 : Done.end + 1) : clock) }
                Group {
                    if let difference, let morph, morph.swapped {
                        PullMetric(value: Self.signed(difference), unit: "s", size: metricSize)
                            .foregroundStyle(Palette.muted)
                            .accessibilityLabel(Self.spoken(difference))
                    } else {
                        PullMetric(value: duration.map { shotTime(Double($0) / 10) } ?? "—", unit: "s", size: metricSize)
                    }
                }
                .opacity(morph?.opacity ?? 1)
                .offset(y: reduceMotion ? 0 : morph?.offset ?? 0)
                .frame(width: geo.size.width, height: metricSize * 1.2)
                .position(x: geo.size.width / 2, y: mid - lift)

                VStack(spacing: 0) {
                    if !details.isEmpty {
                        Text(details)
                            .font(.system(size: Done.detailsSize))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(height: Done.detailsLine)
                            .padding(.horizontal, 12)
                            .rise(t, at: 0.5, reduceMotion: reduceMotion)
                    }
                    if beanShown, let bean {
                        Text(bean)
                            .font(.system(size: Done.detailsSize))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.8)
                            .frame(height: Done.detailsLine)
                            .padding(.horizontal, 12)
                            .rise(t, at: 0.55, reduceMotion: reduceMotion)
                    }
                    savedRow(t)
                        .frame(height: Done.savedLine)
                        .padding(.top, details.isEmpty && !beanShown ? Done.detailsLine + Done.savedGap : Done.savedGap)
                        .rise(t, at: 0.75, reduceMotion: reduceMotion)
                    if let sub = status.sub {
                        Text(sub)
                            .font(.system(size: Done.subSize))
                            .foregroundStyle(Palette.dim)
                            .lineLimit(2)
                            .padding(.top, 4)
                            .rise(t, at: 0.9, reduceMotion: reduceMotion)
                    }
                    if let trend {
                        PullDoneCurve(trend: trend, reveal: reduceMotion ? 1 : Done.linear(t, from: 0.7, over: 4.4), dimmed: dimmed)
                            .frame(width: Done.strip.width, height: Done.strip.height)
                            .padding(.top, Done.stripGap)
                            .opacity(reduceMotion ? Done.ease.at(t, from: 0.5, over: 0.6) : 1)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(width: geo.size.width)
                .padding(.top, mid + Done.detailsGap - up)

                VStack(spacing: 6) {
                    actions()
                    if countsDown {
                        let drop = drained ? max(clock, Done.outlineEnd) : clock
                        Button(action: back) {
                            PullCountdownDrop(
                                crema: Done.easeIn.at(drop, from: 1.2, over: 1.2),
                                outline: Done.linear(drop, from: 2.4, over: Done.outlineEnd - 2.4)
                            )
                            .frame(width: Done.drop.width, height: Done.drop.height)
                            .padding(8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Back to Pull")
                        .rise(clock, at: 1.1, reduceMotion: reduceMotion)
                        .opacity(dimmed ? 0 : 1)
                        .disabled(dimmed)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                .padding(.bottom, Done.dropBottom - (countsDown ? 8 : 0))
            }
        }
        #if os(watchOS)
        // The hub's geometry is measured from the whole screen; on the watch
        // the safe area would leave the strip no room above the drop.
        .ignoresSafeArea()
        #endif
    }

    private var beanShown: Bool { bean.map { !$0.isEmpty } ?? false }

    private func takePrevious(_ previous: Int?) {
        guard difference == nil, let previous, let duration, previous != duration,
              Date.now.timeIntervalSince(shownAt) < Done.morphAt else { return }
        difference = duration - previous
    }

    /// "+0.9", "−1.2" (a real minus, as on the hub).
    static func signed(_ tenths: Int) -> String {
        (tenths > 0 ? "+" : "\u{2212}") + shotTime(Double(abs(tenths)) / 10)
    }

    static func spoken(_ tenths: Int) -> String {
        "\(shotTime(Double(abs(tenths)) / 10)) seconds \(tenths > 0 ? "longer" : "shorter") than the bag's last shot"
    }

    private func savedRow(_ t: Double) -> some View {
        HStack(spacing: Done.checkGap) {
            if let check = status.check {
                PullCheckMark()
                    .trim(from: 0, to: reduceMotion ? 1 : Done.ease.at(t, from: 0.95, over: 0.5))
                    .stroke(color(check), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: Done.check, height: Done.check)
                    .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4), value: check)
                    .accessibilityHidden(true)
            }
            Text(status.text)
                .font(.system(size: Done.savedSize))
                .foregroundStyle(status.check.map(color) ?? Palette.muted)
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4), value: status.check)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
    }

    private func color(_ check: ShotSaveCheck) -> Color {
        check == .server ? Palette.green : Palette.muted
    }
}

/// The 16 x 16 check, drawn in with `trim`.
struct PullCheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 16
        var path = Path()
        path.move(to: CGPoint(x: 3 * s, y: 8.5 * s))
        path.addLine(to: CGPoint(x: 6.5 * s, y: 12 * s))
        path.addLine(to: CGPoint(x: 13 * s, y: 4.5 * s))
        return path
    }
}

/// The hub's trendline: weight (crema) over flow (muted), each scaled to its
/// own maximum, no axes. Drawn whole and revealed from the left (a clip, not
/// a trim, so a steep rise doesn't draw faster than a flat pre-infusion),
/// with a crema dot at the weight's head while it draws.
struct PullDoneCurve: View {
    let trend: ShotTrend
    /// 0...1 of the way across.
    let reveal: Double
    /// Muted for the watch's dimmed screen.
    var dimmed = false

    var body: some View {
        Canvas { context, size in
            let inset = Done.head / 2
            let box = CGRect(x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset)
            let weight = points(trend.weight, in: box)
            let flow = points(trend.flow, in: box)
            let cut = box.minX + box.width * reveal
            // Always clipped, also once whole, so the last frame of the reveal
            // and the settled curve are drawn the same way.
            var clipped = context
            clipped.clip(to: Path(CGRect(x: 0, y: 0, width: reveal < 1 ? cut : size.width, height: size.height)))
            let style = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
            clipped.stroke(Path { $0.addLines(flow) }, with: .color(dimmed ? Palette.dim : Palette.muted), style: style(Done.flowStroke))
            clipped.stroke(Path { $0.addLines(weight) }, with: .color(dimmed ? Palette.muted : Palette.crema),
                           style: style(Done.weightStroke))
            if reveal > 0, reveal < 1, let head = Self.head(weight, at: cut) {
                context.fill(Path(ellipseIn: CGRect(x: head.x - inset, y: head.y - inset, width: Done.head, height: Done.head)),
                             with: .color(Palette.crema))
            }
        }
        .accessibilityLabel("Pull curve: weight and flow")
    }

    private func points(_ samples: [ShotSample], in box: CGRect) -> [CGPoint] {
        let maximum = max(samples.map(\.grams).max() ?? 0, 0.001)
        let n = Double(max(samples.count - 1, 1))
        return samples.enumerated().map { index, sample in
            CGPoint(x: box.minX + box.width * Double(index) / n,
                    y: box.maxY - box.height * max(0, sample.grams) / maximum)
        }
    }

    private static func head(_ line: [CGPoint], at x: CGFloat) -> CGPoint? {
        guard let first = line.first, x >= first.x else { return nil }
        for (a, b) in zip(line, line.dropFirst()) where b.x >= x {
            let f = b.x > a.x ? (x - a.x) / (b.x - a.x) : 0
            return CGPoint(x: x, y: a.y + (b.y - a.y) * f)
        }
        return line.last
    }
}

/// The countdown drop: `Track` underneath, the `Muted` outline unwinding on
/// top, the crema curve draining first.
struct PullCountdownDrop: View {
    /// 0...1 drained.
    let crema: Double
    /// 0...1 unwound.
    let outline: Double

    var body: some View {
        GeometryReader { geo in
            let bounds = PullMark.viewBox
            let scale = min(geo.size.width / bounds.width, geo.size.height / bounds.height)
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            let stroke = StrokeStyle(lineWidth: 6 * scale, lineCap: .round, lineJoin: .round)
            ZStack {
                Path(PullMark.outline).applying(transform).stroke(Palette.track, style: stroke)
                // Hidden when unwound: a round cap would leave a dot.
                Path(PullMark.outline).applying(transform).trim(from: 0, to: 1 - outline)
                    .stroke(Palette.muted, style: stroke)
                    .opacity(outline < 1 ? 1 : 0)
                Path(PullMark.inner).applying(transform).trim(from: 0, to: 1 - crema)
                    .stroke(Palette.crema, style: stroke)
                    .opacity(crema < 1 ? 1 : 0)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Where the done screen's curve strip sits, so the running screen's live
/// curve can sit in the same place and the curve stays put between the two.
enum PullCurveStrip {
    static var size: CGSize { Done.strip }
    /// From the screen's centre to the strip's top (no sub line).
    static var topFromCentre: CGFloat {
        Done.detailsGap - Done.textUp + Done.detailsLine + Done.savedGap + Done.savedLine + Done.stripGap
    }
    static var weightStroke: CGFloat { Done.weightStroke }
    static var flowStroke: CGFloat { Done.flowStroke }
    static var head: CGFloat { Done.head }
}

/// Sizes and timings per platform (design/components.md, "Pull curve").
/// Brew's done screen (BrewFinished) uses the same.
enum Done {
    /// The logic goes back to Pull here.
    static let end = 7.1
    /// The drop's outline is gone a beat before that (the hub's runs to
    /// 7.0), so the empty drop is on screen when the watch switches.
    static let outlineEnd = 6.8
    #if os(watchOS)
    static let lift: CGFloat = 25
    static let liftWithCurve: CGFloat = 47
    static let textUp: CGFloat = 22
    static let detailsGap: CGFloat = 8
    static let savedGap: CGFloat = 6
    static let stripGap: CGFloat = 10
    static let strip = CGSize(width: 166, height: 36)
    static let weightStroke: CGFloat = 1.5
    static let flowStroke: CGFloat = 1
    static let head: CGFloat = 4
    static let detailsSize: CGFloat = 15
    static let detailsLine: CGFloat = 19
    static let savedSize: CGFloat = 14
    static let savedLine: CGFloat = 18
    static let subSize: CGFloat = 12
    static let check: CGFloat = 14
    static let checkGap: CGFloat = 5
    static let drop = CGSize(width: 14, height: 16)
    static let dropBottom: CGFloat = 8
    static let rise: CGFloat = 6
    #else
    static let lift: CGFloat = 51
    static let liftWithCurve: CGFloat = 95
    static let textUp: CGFloat = 44
    static let detailsGap: CGFloat = 6
    static let savedGap: CGFloat = 12
    static let stripGap: CGFloat = 28
    static let strip = CGSize(width: 272, height: 70)
    static let weightStroke: CGFloat = 2
    static let flowStroke: CGFloat = 1.5
    static let head: CGFloat = 6
    static let detailsSize: CGFloat = 17
    static let detailsLine: CGFloat = 22
    static let savedSize: CGFloat = 15
    static let savedLine: CGFloat = 20
    static let subSize: CGFloat = 13
    static let check: CGFloat = 16
    static let checkGap: CGFloat = 7
    static let drop = CGSize(width: 22, height: 25)
    static let dropBottom: CGFloat = 40
    static let rise: CGFloat = 10
    #endif

    static let ease = Bezier(0.25, 0.1, 0.25, 1)
    static let standard = Bezier(0.2, 0.8, 0.2, 1)
    static let easeIn = Bezier(0.42, 0, 1, 1)

    static func linear(_ t: Double, from start: Double, over length: Double) -> Double {
        min(max((t - start) / length, 0), 1)
    }

    /// The time turns into the difference (`done.rs` MORPH_*): it fades out
    /// over 0.15 s from 4.7 s, then the difference rises in over 0.3 s.
    static let morphAt = 4.7

    static func morph(_ t: Double) -> (swapped: Bool, opacity: Double, offset: CGFloat) {
        if t < morphAt { return (false, 1, 0) }
        if t < morphAt + 0.15 { return (false, 1 - ease.at(t, from: morphAt, over: 0.15), 0) }
        let e = ease.at(t, from: morphAt + 0.15, over: 0.3)
        return (true, e, rise * (1 - e))
    }
}

/// A CSS cubic-bezier timing function, evaluated at elapsed time.
struct Bezier {
    let x1, y1, x2, y2: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    func at(_ t: Double, from start: Double, over length: Double) -> Double {
        let p = Done.linear(t, from: start, over: length)
        guard p > 0, p < 1 else { return p }
        // Solve x(s) = p for s by Newton's method, then return y(s).
        var s = p
        for _ in 0..<8 {
            let x = curve(s, x1, x2) - p
            let dx = slope(s, x1, x2)
            guard abs(dx) > 1e-6 else { break }
            s = min(max(s - x / dx, 0), 1)
        }
        return curve(s, y1, y2)
    }

    private func curve(_ s: Double, _ a: Double, _ b: Double) -> Double {
        3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s
    }

    private func slope(_ s: Double, _ a: Double, _ b: Double) -> Double {
        3 * a * (1 - s) * (1 - s) + 6 * (b - a) * s * (1 - s) + 3 * (1 - b) * s * s
    }
}

extension View {
    /// Fade in from below (CSS ease, 600 ms).
    func rise(_ t: Double, at start: Double, reduceMotion: Bool) -> some View {
        let p = Done.ease.at(t, from: start, over: 0.6)
        return opacity(p).offset(y: reduceMotion ? 0 : Done.rise * (1 - p))
    }
}

#if os(iOS)
/// The running shot's weight and flow, drawn like the done screen's strip and
/// in its place: weight (crema) over flow (muted), each scaled to its own
/// maximum so far, a crema dot at the newest weight. The time axis runs to
/// 35 s and grows with a longer shot.
struct PullLiveCurve: View {
    let weight: [[ShotSample]]
    let flow: [[ShotFlowSample]]

    var body: some View {
        Canvas { context, size in
            let inset = PullCurveStrip.head / 2
            let box = CGRect(x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset)
            let end = max(35, weight.last?.last?.seconds ?? 0)
            let flowLines = flow.map { $0.map { ShotSample(seconds: $0.seconds, grams: $0.gramsPerSecond) } }
            let style = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
            for line in Self.lines(flowLines, in: box, end: end) where line.count > 1 {
                context.stroke(Path { $0.addLines(line) }, with: .color(Palette.muted), style: style(PullCurveStrip.flowStroke))
            }
            let weightLines = Self.lines(weight, in: box, end: end)
            for line in weightLines where line.count > 1 {
                context.stroke(Path { $0.addLines(line) }, with: .color(Palette.crema), style: style(PullCurveStrip.weightStroke))
            }
            if let head = weightLines.last?.last {
                context.fill(Path(ellipseIn: CGRect(x: head.x - inset, y: head.y - inset,
                                                    width: PullCurveStrip.head, height: PullCurveStrip.head)),
                             with: .color(Palette.crema))
            }
        }
        .accessibilityLabel("Live weight and flow")
    }

    private static func lines(_ segments: [[ShotSample]], in box: CGRect, end: Double) -> [[CGPoint]] {
        let maximum = max(segments.flatMap { $0.map(\.grams) }.max() ?? 0, 0.001)
        return segments.map { segment in
            segment.map { sample in
                CGPoint(x: box.minX + box.width * min(sample.seconds / end, 1),
                        y: box.maxY - box.height * max(0, sample.grams) / maximum)
            }
        }
    }
}
#endif
