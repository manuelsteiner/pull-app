import SwiftUI

struct PullWakeView: View {
    let finish: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var startedAt: ContinuousClock.Instant?

    #if os(watchOS)
    private let markWidth: CGFloat = 48
    private let wordSize: CGFloat = 12
    private let gap: CGFloat = 9
    private let launchHandoff: Duration = .milliseconds(500)
    #else
    private let markWidth: CGFloat = 80
    private let wordSize: CGFloat = 17
    private let gap: CGFloat = 18
    private let launchHandoff: Duration = .milliseconds(250)
    #endif

    var body: some View {
        TimelineView(.animation) { _ in
            let time = startedAt?.duration(to: .now).components
            let elapsed = time.map { Double($0.seconds) + Double($0.attoseconds) / 1e18 } ?? 0
            let scale = markWidth / PullMark.viewBox.width
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            let stroke = StrokeStyle(lineWidth: 1.5 * scale, lineCap: .round, lineJoin: .round)
            let word = WakeTiming.word.progress(at: elapsed)

            ZStack {
                Palette.background.ignoresSafeArea()
                VStack(spacing: gap) {
                    ZStack {
                        Path(PullMark.outline).applying(transform)
                            .trimmedPath(from: 0, to: WakeTiming.outline.progress(at: elapsed))
                            .stroke(Palette.text, style: stroke)
                        Path(PullMark.inner).applying(transform)
                            .trimmedPath(from: 0, to: WakeTiming.inner.progress(at: elapsed))
                            .stroke(Palette.crema, style: stroke)
                    }
                    .frame(width: markWidth, height: PullMark.viewBox.height * scale)

                    Text("PULL")
                        .font(.system(size: wordSize, weight: .regular))
                        .tracking(wordSize * 0.35)
                        .padding(.leading, wordSize * 0.35)
                        .opacity(word)
                        .offset(y: (1 - word) * 6 * scale)
                }
                .offset(y: -gap)
            }
            .opacity(1 - WakeTiming.dismiss.progress(at: elapsed))
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: finish)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Skip launch animation")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { finish() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            do {
                if startedAt == nil {
                    // Give the system launch surface time to hand off to the blank SwiftUI frame.
                    try await Task.sleep(for: launchHandoff)
                    startedAt = .now
                }
                guard let startedAt else { return }
                try await ContinuousClock().sleep(until: startedAt.advanced(by: .seconds(WakeTiming.dismiss.end)))
            } catch {
                return
            }
            finish()
        }
    }
}

struct WakeTiming {
    static let outline = Self(start: 0, duration: 1.4)
    static let inner = Self(start: 0.8, duration: 1)
    static let word = Self(start: 1, duration: 0.8)
    static let dismiss = Self(start: 2.8, duration: 0.5)

    private static let ease = UnitCurve.bezier(
        startControlPoint: .init(x: 0.25, y: 0.1),
        endControlPoint: .init(x: 0.25, y: 1)
    )

    let start: Double
    let duration: Double
    var end: Double { start + duration }

    func progress(at time: Double) -> Double {
        Self.ease.value(at: min(1, max(0, (time - start) / duration)))
    }
}
