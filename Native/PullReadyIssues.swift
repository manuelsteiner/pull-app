import SwiftUI
#if os(watchOS)
import WatchKit
#endif

/// A problem on a ready screen, shown as an icon in the status row (design/
/// README.md "Ready issues"). Pull and Brew share the icons, the order,
/// the label and the timing; each mode reports its own: Pull the ShotStopper,
/// its scale, the server and the tank; Brew the scale and the server.
enum PullReadyIssue: String, CaseIterable {
    case stopper, scale, server, water

    var title: String {
        switch self {
        case .stopper: "Stopper not found"
        case .scale: "Scale not found"
        case .server: "Server offline"
        case .water: "No water"
        }
    }

    var icon: String { "PullProblem" + rawValue.capitalized }

    /// One issue by its name; no water above the rest; else "Connection issues".
    static func label(for issues: Set<PullReadyIssue>) -> String? {
        if issues.count == 1 { return issues.first?.title }
        if issues.contains(.water) { return PullReadyIssue.water.title }
        return issues.isEmpty ? nil : "Connection issues"
    }
}

/// The hub's cue sounds on the iPhone and iPad, a haptic on the watch.
enum PullCue {
    case problem, resolved, success

    @MainActor
    func play() {
        #if os(watchOS)
        WKInterfaceDevice.current().play(self == .problem ? .failure : .success)
        #else
        PullFeedback.shared.play(self == .problem ? "problem" : self == .resolved ? "resolved" : "success")
        #endif
    }
}

/// The issue row's state: when each icon arrived (it pulses for 3 s), the
/// last issues read, and the label, shown for 3 s when issues arrive or the
/// row is tapped (no water stays).
@MainActor
@Observable
final class PullReadyIssues {
    private(set) var arrivals: [PullReadyIssue: Date] = [:]
    /// The issues as last read while the screen was watching. Kept across
    /// a Bluetooth release (wrist down) so a reconnect does not report them anew.
    private(set) var known: Set<PullReadyIssue>?
    private(set) var expanded = false
    private(set) var lastLabel: String?
    private(set) var announcement = UUID()

    func announce() {
        expanded = true
        announcement = UUID()
    }

    /// The issues changed while the screen watches: the cue to play, if any.
    /// `waterBack`: the tank reads water again (a refill is a resolve).
    func update(_ current: Set<PullReadyIssue>, waterBack: Bool) -> PullCue? {
        let previous = known ?? []
        known = current
        let added = current.subtracting(previous)
        arrivals = arrivals.filter { current.contains($0.key) }
        for issue in added { arrivals[issue] = .now }
        if !added.isEmpty {
            if !expanded || PullReadyIssue.label(for: previous) != PullReadyIssue.label(for: current) {
                announce()
            }
            return .problem
        } else if current != previous, previous.subtracting(current) != [.water] || waterBack {
            return .resolved
        }
        return nil
    }

    /// The screen came back (or went away): new issues pulse and show.
    func activeChanged(_ active: Bool, current: Set<PullReadyIssue>) {
        if !active {
            arrivals = [:]
        } else {
            let added = current.subtracting(known ?? [])
            for issue in added { arrivals[issue] = .now }
            known = current
            if !added.isEmpty { announce() }
        }
    }

    func reset() {
        known = nil
        arrivals = [:]
    }

    fileprivate func remember(_ label: String?) {
        if let label { lastLabel = label }
    }

    fileprivate func expireArrivals() async {
        guard let earliest = arrivals.values.min() else { return }
        do { try await Task.sleep(for: .seconds(max(0, earliest.addingTimeInterval(3).timeIntervalSinceNow))) }
        catch { return }
        arrivals = arrivals.filter { Date.now.timeIntervalSince($0.value) < 3 }
    }

    fileprivate func collapse() async {
        guard expanded else { return }
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
        expanded = false
    }

    /// An icon's pulse in its first 3 s, as the hub draws it.
    static func opacity(_ elapsed: TimeInterval) -> Double {
        guard (0..<3).contains(elapsed) else { return 1 }
        let cycle = elapsed.truncatingRemainder(dividingBy: 1.5) / 1.5
        let half = 1 - abs(2 * cycle - 1)
        // The Hub uses the CSS ease-in-out curve (.42, 0, .58, 1) for each half.
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<14 {
            let t = (lower + upper) / 2
            let inverse = 1 - t
            let x = 3 * inverse * t * (0.42 * inverse + 0.58 * t) + t * t * t
            if x < half { lower = t } else { upper = t }
        }
        let t = (lower + upper) / 2
        return 1 - 0.65 * t * t * (3 - 2 * t)
    }

    /// The issue amber (the hub's).
    static let amber = Color(red: 0.89, green: 0.65, blue: 0.36)

    #if os(watchOS)
    static var iconSize: CGFloat { WatchReadyLayout.metrics.iconSize }
    #else
    static let iconSize = PhoneReadyLayout.iconSize
    #endif
}

/// The status row both ready screens put in their status slot: the issue
/// icons in their fixed order, and the label under them. A tap shows the
/// label again.
struct PullReadyIssueRow: View {
    let issues: Set<PullReadyIssue>
    let model: PullReadyIssues
    var dimmed = false
    let identifier: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = PullReadyIssue.allCases.filter { issues.contains($0) }
        let label = PullReadyIssue.label(for: issues)
        let showLabel = label != nil && (model.expanded || issues.contains(.water))
        return Button(action: model.announce) {
            PullReadyStatus(text: label ?? model.lastLabel ?? " ", showsText: showLabel,
                            iconSize: PullReadyIssues.iconSize,
                            fade: reduceMotion || dimmed ? nil : .easeInOut(duration: 0.25)) {
                ForEach(active, id: \.self) { issue in
                    glyph(issue)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.caption2)
        .foregroundStyle(PullReadyIssues.amber)
        .allowsHitTesting(!active.isEmpty)
        .accessibilityHidden(active.isEmpty)
        .accessibilityLabel(active.map(\.title).joined(separator: ", "))
        .accessibilityIdentifier(identifier)
        .onChange(of: label, initial: true) { _, value in model.remember(value) }
    }

    private func glyph(_ issue: PullReadyIssue) -> some View {
        let size = PullReadyIssues.iconSize
        return TimelineView(.animation(paused: reduceMotion || dimmed || model.arrivals[issue] == nil)) { context in
            let elapsed = model.arrivals[issue].map { context.date.timeIntervalSince($0) } ?? 3
            Image(issue.icon).resizable().scaledToFit()
                .frame(width: size, height: size)
                .opacity(reduceMotion || dimmed ? 1 : PullReadyIssues.opacity(elapsed))
        }
    }
}

extension View {
    /// The issue row's clocks: each icon's pulse ends after 3 s, the label after 3 s.
    func pullReadyIssueTimers(_ model: PullReadyIssues) -> some View {
        self
            .task(id: model.arrivals) { await model.expireArrivals() }
            .task(id: model.announcement) { await model.collapse() }
    }
}

/// Whether the server counts as offline: no network or no answer, or a
/// gateway error. Anything else is an answer, so the server is up.
enum PullServerReach {
    static func offline(_ error: Error) -> Bool {
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .networkConnectionLost, .timedOut:
                return true
            default: return false
            }
        }
        if case let PullWebError.status(status) = error, (502...504).contains(status) { return true }
        return false
    }

    /// The check Pull's ready screen makes every 10 s (its machines), for a
    /// screen that has no other: true when the server is offline.
    static func probe(_ device: PullWebCredential) async throws -> Bool {
        do {
            let _: [PullTankMachine.Configured] = try await PullWebAPI.settingsValue(device, path: ["machines"])
            return false
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return offline(error)
        }
    }
}
