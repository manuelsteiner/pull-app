import SwiftUI
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

struct HoldSurface<Label: View>: View {
    let stopping: Bool
    let fullScreen: Bool
    let enabled: Bool
    let action: () -> Void
    var excludedHoldArea: CGRect = .null
    var tapExcludedArea: (() -> Void)? = nil
    var selectBySwipe: ((CGSize) -> Void)? = nil
    #if os(watchOS)
    var swipeChanged: ((Bool) -> Void)? = nil
    var tappedArea: CGRect = .null
    var selectionID: String? = nil
    @GestureState private var swiping = false
    #endif
    @ViewBuilder let label: (Bool) -> Label

    #if os(watchOS)
    @GestureState private var touching = false
    @State private var contact: WatchHoldContact?
    @State private var contactTap: (() -> Void)?
    


    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin: CGPoint?
    @State private var filled = false
    @State private var cancelled = false
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        surface
            .onChange(of: enabled) { _, active in if !active { invalidateHold() } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { invalidateHold() } }
            .onDisappear { invalidateHold() }
    }

    private var surface: some View {
        let content = label(fullScreen ? origin != nil : filled)
            .background {
                #if os(watchOS)
                if fullScreen && enabled {
                    GeometryReader { geometry in
                        if let origin {
                            let frame = geometry.frame(in: .global)
                            WatchHoldDisc(
                                center: CGPoint(x: origin.x - frame.minX, y: origin.y - frame.minY),
                                progress: filled ? 1 : 0
                            )
                            .fill(stopping ? Palette.watchStopHold : Palette.watchStartHold)
                        }
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
                #else
                GeometryReader { geometry in
                    Rectangle().fill((stopping ? Palette.muted : Palette.crema).opacity(0.22))
                        .frame(width: filled ? geometry.size.width : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .clipShape(Capsule())
                #endif
            }
            .overlay {
                if !fullScreen { Capsule().strokeBorder(Palette.line, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        #if os(watchOS)
        return content.overlay {
            if enabled || selectBySwipe != nil || tapExcludedArea != nil {
                // Capture touches above the carousel's focus and buttons. The
                // underlying accessibility actions still operate independently.
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .gesture(watchTouch)
            }
        }
        .onChange(of: selectionID) { _, _ in
            contact?.invalidate()
            interrupt()
        }
        .onChange(of: swiping) { _, active in swipeChanged?(active) }
        .onChange(of: touching) { _, active in if !active { release() } }
        // Double tap (Series 9, Ultra 2 and later) fires the watch's primary action, which is this button.
        .background {
            if enabled {
                Button(stopping ? "Stop" : "Start", action: doubleTapped)
                    .buttonStyle(.plain)
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .handGestureShortcut(.primaryAction)
                    .accessibilityHidden(true)
            }
        }
        #else
        return content.gesture(HoldTouch(
            began: { begin(at: .zero) },
            movedAway: interrupt,
            ended: release
        ))
        #endif
    }

    #if os(watchOS)
    private func doubleTapped() {
        guard enabled, scenePhase == .active else { return }
        interrupt()
        WKInterfaceDevice.current().play(stopping ? .stop : .start)
        action()
    }

    private var watchTouch: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .updating($swiping) { value, state, _ in
                let x = abs(value.translation.width)
                if x > 10, x > abs(value.translation.height) * 1.5 { state = true }
            }
            .onChanged { value in
                if contact == nil {
                    contact = WatchHoldContact(at: value.time,
                                               allowsHold: !excludedHoldArea.contains(value.startLocation))
                    contactTap = tappedArea.contains(value.startLocation) ? tapExcludedArea : nil
                }
                contact?.move(value.translation)
                if contact?.allowsHold == true { begin(at: value.startLocation) }
                else { interrupt() }
            }
            .onEnded { value in
                switch contact?.end(at: value.time, translation: value.translation) {
                case .swipe: selectBySwipe?(value.translation)
                case .tap: contactTap?()
                default: break
                }
                release()
            }
    }
    #endif

    private func begin(at point: CGPoint) {
        guard enabled, scenePhase == .active, !cancelled, holdTask == nil else { return }
        origin = point
        let duration = fullScreen ? 0.75 : 0.7
        let fillAnimation: Animation = fullScreen
            ? .timingCurve(0.25, 0.1, 0.25, 1, duration: duration)
            : .timingCurve(0.33, 1, 0.68, 1, duration: duration)
        let clock = ContinuousClock()
        let began = clock.now
        if !fullScreen {
            withAnimation(reduceMotion ? nil : fillAnimation) { filled = true }
        }
        holdTask = Task { @MainActor in
            do {
                if fullScreen {
                    try await clock.sleep(until: began.advanced(by: .milliseconds(150)))
                    #if os(watchOS)
                    WKInterfaceDevice.current().play(.click)
                    #endif
                    withAnimation(reduceMotion ? nil : fillAnimation) { filled = true }
                }
                try await clock.sleep(until: began.advanced(by: .seconds(duration + (fullScreen ? 0.15 : 0))))
                try Task.checkCancellation()
                #if os(watchOS)
                guard contact?.claimHold() == true else { return }
                WKInterfaceDevice.current().play(stopping ? .stop : .start)
                #endif
                interrupt()
                action()
            } catch {
                return
            }
        }
    }

    private func release() {
        #if os(watchOS)
        contact = nil
        contactTap = nil
        #endif
        cancel()
        cancelled = false
    }

    private func invalidateHold() {
        #if os(watchOS)
        contact?.invalidate()
        #endif
        interrupt()
    }

    private func interrupt() {
        if holdTask != nil { cancelled = true }
        cancel()
    }

    private func cancel() {
        holdTask?.cancel()
        holdTask = nil
        origin = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { filled = false }
    }
}

#if os(iOS)
private struct HoldTouch: UIGestureRecognizerRepresentable {
    let began: () -> Void
    let movedAway: () -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let location = recognizer.location(in: nil)
        switch recognizer.state {
        case .began:
            context.coordinator.origin = location
            began()
        case .changed:
            let origin = context.coordinator.origin
            if hypot(location.x - origin.x, location.y - origin.y) > 24 { movedAway() }
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var origin = CGPoint.zero

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
#endif

// The drawing bounds are the full display, while the label keeps its safe area.
struct WatchHoldDisc: Shape {
    let center: CGPoint
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let horizontal = max(abs(center.x - rect.minX), abs(center.x - rect.maxX))
        let vertical = max(abs(center.y - rect.minY), abs(center.y - rect.maxY))
        let radius = hypot(horizontal, vertical) * progress
        return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                      width: 2 * radius, height: 2 * radius))
    }
}


