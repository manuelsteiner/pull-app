#if os(iOS)
import SwiftUI

/// Empty-state line art in the icons' style (round caps and joins, one
/// stroke weight), drawn in once when it appears: the outline first, then
/// the crema accents. Static with Reduce Motion. The same paths are in
/// `design/assets/empty-*.svg` for Pull Web (96 × 80 view box).
struct PullEmptyArt: View {
    enum Kind { case cup, bag }

    let kind: Kind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        ZStack {
            ForEach(Array(strokes.enumerated()), id: \.offset) { index, stroke in
                ArtShape(path: stroke.path)
                    .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                    .stroke(stroke.accent ? Palette.crema : Palette.muted,
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .animation(.easeOut(duration: stroke.accent ? 0.6 : 0.9).delay(stroke.delay), value: drawn)
            }
        }
        .frame(width: 96, height: 80)
        .onAppear { drawn = true }
        .accessibilityHidden(true)
    }

    private struct Stroke {
        let path: Path
        var accent = false
        var delay = 0.0
    }

    private var strokes: [Stroke] {
        switch kind {
        case .cup:
            // An empty espresso cup on its saucer, steam rising.
            return [
                Stroke(path: Path { p in
                    p.move(to: .init(x: 28, y: 36)); p.addLine(to: .init(x: 64, y: 36)); p.addLine(to: .init(x: 64, y: 48))
                    p.addQuadCurve(to: .init(x: 50, y: 62), control: .init(x: 64, y: 62)); p.addLine(to: .init(x: 42, y: 62))
                    p.addQuadCurve(to: .init(x: 28, y: 48), control: .init(x: 28, y: 62)); p.closeSubpath()
                }),
                Stroke(path: Path { p in
                    p.move(to: .init(x: 64, y: 40)); p.addLine(to: .init(x: 68, y: 40))
                    p.addQuadCurve(to: .init(x: 74, y: 46), control: .init(x: 74, y: 40))
                    p.addQuadCurve(to: .init(x: 68, y: 52), control: .init(x: 74, y: 52)); p.addLine(to: .init(x: 64, y: 52))
                }, delay: 0.15),
                Stroke(path: Path { p in p.move(to: .init(x: 18, y: 68)); p.addLine(to: .init(x: 74, y: 68)) }, delay: 0.25),
                Stroke(path: steam(x: 41), accent: true, delay: 0.6),
                Stroke(path: steam(x: 51), accent: true, delay: 0.75),
            ]
        case .bag:
            // A coffee bag, its fold and label, two beans beside it.
            return [
                Stroke(path: Path { p in
                    p.move(to: .init(x: 33, y: 10)); p.addLine(to: .init(x: 63, y: 10)); p.addLine(to: .init(x: 69, y: 22))
                    p.addLine(to: .init(x: 69, y: 66)); p.addQuadCurve(to: .init(x: 63, y: 72), control: .init(x: 69, y: 72))
                    p.addLine(to: .init(x: 33, y: 72)); p.addQuadCurve(to: .init(x: 27, y: 66), control: .init(x: 27, y: 72))
                    p.addLine(to: .init(x: 27, y: 22)); p.closeSubpath()
                }),
                Stroke(path: Path { p in p.move(to: .init(x: 27, y: 22)); p.addLine(to: .init(x: 69, y: 22)) }, delay: 0.2),
                Stroke(path: Path { p in p.move(to: .init(x: 41, y: 44)); p.addLine(to: .init(x: 55, y: 44)) }, delay: 0.35),
                Stroke(path: bean(x: 80, y: 56), accent: true, delay: 0.6),
                Stroke(path: bean(x: 85, y: 68), accent: true, delay: 0.75),
            ]
        }
    }

    private func steam(x: CGFloat) -> Path {
        Path { p in
            p.move(to: .init(x: x, y: 28))
            p.addQuadCurve(to: .init(x: x, y: 19), control: .init(x: x - 5, y: 23.5))
            p.addQuadCurve(to: .init(x: x, y: 10), control: .init(x: x + 5, y: 14.5))
        }
    }

    /// A bean: an oval with its crease (a small S), centred on x, y.
    private func bean(x: CGFloat, y: CGFloat) -> Path {
        Path { p in
            p.move(to: .init(x: x, y: y - 5))
            p.addQuadCurve(to: .init(x: x + 4, y: y), control: .init(x: x + 4, y: y - 5))
            p.addQuadCurve(to: .init(x: x, y: y + 5), control: .init(x: x + 4, y: y + 5))
            p.addQuadCurve(to: .init(x: x - 4, y: y), control: .init(x: x - 4, y: y + 5))
            p.addQuadCurve(to: .init(x: x, y: y - 5), control: .init(x: x - 4, y: y - 5))
            p.move(to: .init(x: x, y: y - 5))
            p.addQuadCurve(to: .init(x: x, y: y + 5), control: .init(x: x - 2, y: y))
        }
    }
}

/// A path drawn in the 96 × 80 view box, scaled to fit the frame.
private struct ArtShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 96, rect.height / 80)
        return path.applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}

/// A list's empty state: the art, a title and one line on what to do.
struct PullEmptyState: View {
    let kind: PullEmptyArt.Kind
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            PullEmptyArt(kind: kind)
            VStack(spacing: 4) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }
}
#endif

#if os(iOS)
/// One of the shot page's numbers: a small label, the value large with its
/// unit, and a dim context line ("goal 36 g"). The digits roll up from zero
/// once when the page opens (numeric text transition), and not with Reduce Motion.
struct PullStat: View {
    let title: String
    let value: Double
    var unit: String? = nil
    /// Before the value, small: "1:" for a ratio.
    var lead: String? = nil
    var note: String? = nil
    let spoken: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let lead { Text(lead).font(.system(size: 17)).foregroundStyle(Palette.muted) }
                Text(shotTime(shown || reduceMotion ? value : 0))
                    .font(.system(size: 34).monospacedDigit())
                    .tracking(-0.7)
                    .contentTransition(.numericText(value: shown ? value : 0))
                if let unit { Text(unit).font(.system(size: 15)).foregroundStyle(Palette.muted) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(note ?? " ").font(.caption).foregroundStyle(Palette.dim).lineLimit(1)
        }
        .onAppear {
            guard !shown else { return }
            withAnimation(.smooth(duration: 0.7).delay(0.1)) { shown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(["\(shotTime(value)) \(spoken)", note].compactMap { $0 }.joined(separator: ", "))
    }
}
#endif
