#if os(iOS)
import SwiftUI

/// Five drops to rate with (Pull Web's `.quick-rate`): crema when set, a
/// faint outline when not. Tap drop n to rate n, tap the set drop to clear.
/// The drops fill one after another, upwards from the old value and emptying
/// downwards towards a lower one; the tapped drop pops. Each slot is a 44 pt
/// square, the drop in it stays small. VoiceOver reads it as one adjustable
/// element. Used as is in the editors (saved with the form) and inside
/// `PullQuickRating` on the detail pages (saved at once).
struct PullDropRating: View {
    @Binding var rating: Int?
    /// The empty drops' outline. The faint default suits the detail pages'
    /// dark cards; on the system's lighter form rows it disappears.
    var outline: Color = Palette.dotInactive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    /// The value before the last change, for the order of the fill.
    @State private var from = 0
    @State private var pops = [Int](repeating: 0, count: 5)
    @State private var taps = 0

    static let slot: CGFloat = 44
    static let dropHeight: CGFloat = 15
    /// From the last slot's edge to its drop's edge: the caller pulls the
    /// strip out by this so the last drop lines up with the column.
    static var trailingInset: CGFloat {
        let bounds = PullMark.outline.boundingBoxOfPath
        return (slot - bounds.width * dropHeight / bounds.height) / 2
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { value in
                Button { tap(value) } label: {
                    RatingDrop(filled: value <= (rating ?? 0), outline: outline, pops: pops[value - 1])
                        .animation(reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.16)
                            .delay(Double(order(value)) * 0.035), value: rating)
                        .frame(width: Self.slot, height: Self.slot)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .opacity(isEnabled ? 1 : 0.5)
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(rating.map { "\($0) of 5" } ?? "not rated")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(min((rating ?? 0) + 1, 5))
            case .decrement: set(rating.flatMap { $0 > 1 ? $0 - 1 : nil })
            @unknown default: break
            }
        }
    }

    /// Steps of 35 ms: the drops between the old and the new value go in
    /// turn, nearest the old value first (Pull Web's `--i`).
    private func order(_ value: Int) -> Int {
        let new = rating ?? 0
        return new >= from ? max(0, value - from - 1) : max(0, from - value)
    }

    private func tap(_ value: Int) {
        let new = rating == value ? nil : value
        if new != nil, !reduceMotion { pops[value - 1] += 1 }
        taps += 1
        set(new)
    }

    private func set(_ new: Int?) {
        guard new != rating else { return }
        from = rating ?? 0
        rating = new
    }
}

/// "Rating" and the drops, as a form row: the value is saved with the form.
struct PullDropRatingRow: View {
    @Binding var rating: Int?

    var body: some View {
        LabeledContent("Rating") {
            PullDropRating(rating: $rating, outline: Palette.muted)
                .padding(.vertical, -10)
                .padding(.trailing, -PullDropRating.trailingInset)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The app's drop (`PullMark.outline`), outlined or filled in crema.
private struct RatingDrop: View {
    let filled: Bool
    let outline: Color
    let pops: Int

    var body: some View {
        let bounds = PullMark.outline.boundingBoxOfPath
        let scale = PullDropRating.dropHeight / bounds.height
        let path = Path(PullMark.outline).applying(
            CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -bounds.minX, y: -bounds.minY))
        ZStack {
            path.fill(filled ? Palette.crema : Color.clear)
            path.stroke(filled ? Palette.crema : outline,
                        style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .frame(width: bounds.width * scale, height: bounds.height * scale)
        // Pull Web's `drop-pop`: up to 1.35 and 2 pt higher, then a spring back.
        .keyframeAnimator(initialValue: Pop(), trigger: pops) { drop, pop in
            drop.scaleEffect(pop.scale).offset(y: pop.lift)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                CubicKeyframe(1.35, duration: 0.144)
                SpringKeyframe(1, duration: 0.216, spring: .snappy)
            }
            KeyframeTrack(\.lift) {
                CubicKeyframe(-2, duration: 0.144)
                SpringKeyframe(0, duration: 0.216, spring: .snappy)
            }
        }
    }

    private struct Pop {
        var scale: CGFloat = 1
        var lift: CGFloat = 0
    }
}

/// The drops on a detail page: a tap shows at once and saves in the
/// background. Saves go one at a time and only the latest tap counts: a tap
/// while one is on its way waits and is sent after it. "✓ Saved" shows to
/// the left of the drops for 1.6 s (the drops stay put); a failed save puts
/// the last saved value back and says why.
struct PullQuickRating: View {
    /// The value the server has.
    let rating: Int?
    let save: (Int?) async throws -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Int?
    @State private var saved: Int?
    @State private var sending = false
    @State private var queued: Int??
    @State private var note: Note?

    private enum Note: Equatable {
        case done(String, UUID)
        case failed(String)
    }

    var body: some View {
        HStack(spacing: 4) {
            if let note {
                noteView(note)
                    .transition(.opacity)
            }
            PullDropRating(rating: Binding(get: { shown }, set: { change($0) }))
                .padding(.vertical, -10)
                .padding(.trailing, -PullDropRating.trailingInset)
        }
        .onAppear {
            shown = rating
            saved = rating
        }
        .onChange(of: rating) { _, new in
            guard !sending, queued == nil else { return }
            shown = new
            saved = new
        }
    }

    @ViewBuilder private func noteView(_ note: Note) -> some View {
        switch note {
        case .done(let text, let id):
            HStack(spacing: 4) {
                PullCheckMark()
                    .stroke(Palette.green, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 12, height: 12)
                Text(text)
            }
            .font(.footnote).foregroundStyle(Palette.muted)
            .task(id: id) {
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4)) {
                    if self.note == note { self.note = nil }
                }
            }
        case .failed(let message):
            Text(message)
                .font(.footnote).foregroundStyle(Palette.amber)
                .lineLimit(2).multilineTextAlignment(.trailing)
        }
    }

    private func change(_ new: Int?) {
        shown = new
        note = nil
        if sending {
            queued = .some(new)
        } else {
            send(new)
        }
    }

    private func send(_ value: Int?) {
        sending = true
        Task {
            var failure: Error?
            do {
                try await save(value)
                saved = value
            } catch {
                failure = error
            }
            if let next = queued {
                queued = nil
                if next != saved || failure != nil {
                    send(next)
                    return
                }
            }
            sending = false
            let fade = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.2)
            if let failure {
                shown = saved
                guard !(failure is CancellationError) else { return }
                withAnimation(reduceMotion ? nil : fade) { note = .failed(PullWebError.message(failure)) }
            } else {
                withAnimation(reduceMotion ? nil : fade) {
                    note = .done(value == nil ? "Cleared" : "Saved", UUID())
                }
            }
        }
    }
}
#endif
