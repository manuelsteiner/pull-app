import SwiftUI

/// Pull or Brew, remembered, and mirrored between the iPhone and the watch
/// (the later change wins; WatchPairingLink carries it).
@MainActor
@Observable
final class PullModeStore {
    static let shared = PullModeStore()

    private(set) var mode: PullMode
    private var changedAt: Double

    private static let modeKey = "pullMode"
    private static let changedKey = "pullModeChangedAt"

    private init() {
        mode = UserDefaults.standard.string(forKey: Self.modeKey).flatMap(PullMode.init) ?? .pull
        changedAt = UserDefaults.standard.double(forKey: Self.changedKey)
    }

    func set(_ mode: PullMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        changedAt = Date.now.timeIntervalSince1970
        persist()
        WatchPairingLink.shared.publishMode(mode, at: changedAt)
    }

    /// From the other device: taken when it is newer than ours.
    func receive(_ mode: PullMode, at: Double) {
        guard at > changedAt else { return }
        changedAt = at
        if mode != self.mode { self.mode = mode }
        persist()
    }

    /// What the other device should start from (sent when the link comes up).
    var mirror: (mode: PullMode, at: Double) { (mode, changedAt) }

    private func persist() {
        UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
        UserDefaults.standard.set(changedAt, forKey: Self.changedKey)
    }
}

/// The mode glyph: the drop for Pull, the dripper for Brew. Drawn as
/// paths in set colours, not template images: in the watch's toolbar the
/// template assets came out as an empty tinted circle. `monochrome` draws
/// every stroke in one colour (the watch's dimmed screen).
struct PullModeGlyph: View {
    let mode: PullMode
    var size: CGFloat = 20
    var monochrome: Color? = nil

    var body: some View {
        Group {
            switch mode {
            case .pull: PullModeDrop(outline: monochrome ?? Palette.text, inner: monochrome ?? Palette.crema,
                                     height: size * 0.9)
            case .brew: BrewGlyph(outline: monochrome ?? Palette.text, drop: monochrome ?? Palette.straw,
                                  height: size * 0.9)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The PULL drop as the tab draws it: the outline in text, the inner arc in crema.
private struct PullModeDrop: View {
    let outline: Color
    let inner: Color
    let height: CGFloat

    var body: some View {
        let box = PullMark.viewBox
        let scale = height / box.height
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let stroke = StrokeStyle(lineWidth: max(1.2, 4.4 * scale), lineCap: .round, lineJoin: .round)
        ZStack(alignment: .topLeading) {
            Path(PullMark.outline).applying(transform).stroke(outline, style: stroke)
            Path(PullMark.inner).applying(transform).stroke(inner, style: stroke)
        }
        .frame(width: box.width * scale, height: height)
    }
}

#if os(watchOS)
/// The watch's top-trailing toolbar button: the glyph of the mode a tap
/// switches to, on glass washed with that mode's accent (Straw for Brew,
/// crema for Pull). Dimmed it goes grey like the gear: no wash, glyph muted.
/// `dimmed` comes from the screen's view: toolbar items are hosted apart
/// and don't reliably see the content's isLuminanceReduced.
struct WatchModeButton: View {
    let current: PullMode
    var dimmed = false
    let action: () -> Void

    private var destination: PullMode { current == .pull ? .brew : .pull }

    var body: some View {
        Button(action: action) {
            PullModeGlyph(mode: destination, size: 18, monochrome: dimmed ? Palette.muted : nil)
        }
        .tint(dimmed ? nil : (destination == .brew ? Palette.straw : Palette.crema).opacity(WatchToolbarTint.wash))
        .accessibilityLabel(destination == .brew ? "Switch to Brew" : "Switch to Pull")
    }
}

/// The watch's top-leading Settings button: plain system glass, not the
/// app's mocha tint; dimmed, its symbol goes muted like the mode glyph.
struct WatchSettingsButton: View {
    var dimmed = false
    let action: () -> Void

    var body: some View {
        Button("Settings", systemImage: "gearshape", action: action)
            .tint(nil)
            .foregroundStyle(dimmed ? AnyShapeStyle(Palette.muted) : AnyShapeStyle(.primary))
    }
}

enum WatchToolbarTint {
    /// How strongly the mode button's glass takes its accent: light, so
    /// the glyph's cream outline still reads on it.
    static let wash = 0.35
}
#endif

#if os(iOS)
/// The Pull column's parent: a Pull | Brew switch above the screen of the
/// mode. It hides while either mode runs or shows a result, so a run
/// can't be left by accident; the running mode stays on screen.
struct PullModeContainer: View {
    let library: PullWebLibrary
    let observer: ShotStopperObserver
    let brew: BrewController
    var visible = true
    private var store: PullModeStore { .shared }

    private var busy: Bool { observer.pullScreenBusy || brew.busy }

    /// A run keeps its mode on screen even if the other device switched.
    private var shown: PullMode {
        if brew.busy { return .brew }
        if observer.pullScreenBusy { return .pull }
        return store.mode
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: Binding(get: { shown }, set: { if !busy { store.set($0) } })) {
                ForEach(PullMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            .padding(.top, 6)
            .opacity(busy ? 0 : 1)
            .disabled(busy)
            .accessibilityHidden(busy)
            .accessibilityIdentifier("pull-mode")
            Group {
                switch shown {
                case .pull:
                    OwnedPullControls(observer: observer, credential: library.credential,
                                      beans: WebBean.carousel(library.pullBeans, mode: .pull), visible: visible)
                case .brew:
                    BrewControls(brew: brew, observer: observer, credential: library.credential,
                                 beans: WebBean.carousel(library.pullBeans, mode: .brew), visible: visible)
                }
            }
            .transition(.opacity)
        }
        .background(Palette.background)
        .animation(.easeInOut(duration: 0.2), value: shown)
        .sensoryFeedback(.selection, trigger: store.mode)
        .onAppear { brew.liveActivity = observer.liveActivity }
        .onChange(of: brew.outbox.lastUpload) { _, receipt in
            guard let receipt, receipt.origin == library.credential?.origin,
                  receipt.deviceID == library.credential?.deviceID else { return }
            Task { await library.refreshAfterShotUpload() }
        }
    }
}
#endif
