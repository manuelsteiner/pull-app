import SwiftUI
#if os(watchOS)
import WatchKit
#endif

@main
struct PullApp: App {
    #if os(iOS)
    @AppStorage("pullAppearance") private var appearance = PullAppearance.system
    @Environment(\.scenePhase) private var scenePhase
    #endif

    var body: some Scene {
        WindowGroup {
            #if os(iOS) && DEBUG
            if WebBeanRowSnapshot.requested { WebBeanRowSnapshot() }
            else if BrewScreenSnapshot.requested != nil { BrewScreenSnapshot() }
            else { root }
            #elseif DEBUG
            if BrewScreenSnapshot.requested != nil { BrewScreenSnapshot() } else { root }
            #else
            root
            #endif
        }
    }

    private var root: some View {
        PullRoot()
            #if os(watchOS)
            .environment(\.colorScheme, .dark)
            .tint(Palette.watchControl)
            #else
            .tint(Palette.text)
            .foregroundStyle(Palette.text)
            // `preferredColorScheme` doesn't undo an override when set
            // back to nil (System), so the windows' style is set directly.
            .onChange(of: appearance, initial: true) { _, appearance in
                appearance.apply()
            }
            // System follows the phone: changed from Control Center or
            // Settings, it is picked up when the app is active again.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { appearance.apply() }
            }
            #endif
    }
}

private struct PullRoot: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showWake = true
    @State private var ownedObserver = ShotStopperObserver()
    @State private var brew = BrewController()

    #if os(watchOS)
    @State private var watchBeans: [WebBean] = []
    @AppStorage("watchBeanCache") private var watchBeanCache = Data()

    private struct WatchBeanCache: Codable {
        let origin: URL
        let deviceID: String
        let beans: [WebBean]
    }
    @State private var showingWatchSettings = false
    /// The send time of a phone brew mirror that went quiet too long.
    @State private var expiredMirror: Date?
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var library = PullWebLibrary()
    @State private var tab = PullTab.pull
    @State private var padTab = PadTab.shots
    @State private var selectedBean: WebBean?
    @State private var selectedWebShot: String?
    @State private var padShotPath: [String] = []
    @State private var wideHistory = false
    @FocusState private var padFocus: PadFocus?
    @State private var pairing: PullPairingPresentation?

    private enum PullTab: Hashable { case pull, beans, shots, stats, settings }
    private enum PadTab: Hashable { case shots, beans, stats, settings }
    private enum PadFocus: Hashable { case pull, shots }
    #endif

    private var wakeVisible: Bool { showWake && !ownedObserver.controlExecution && !brew.busy && !reduceMotion }

    var body: some View {
        ZStack {
            Group {
                #if os(watchOS)
                watchScreen
                #else
                if library.credential == nil {
                    onboarding
                } else {
                    GeometryReader { geometry in
                        if sizeClass == .regular && geometry.size.width >= 580 {
                            padLayout(wide: geometry.size.width >= 1100)
                        } else {
                            compactTabs
                        }
                    }
                }
                #endif
            }
            .allowsHitTesting(!wakeVisible)
            .accessibilityHidden(wakeVisible)

            if wakeVisible {
                PullWakeView { showWake = false }
                    .transition(.identity)
                    .zIndex(1)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            ownedObserver.controlSceneActive(phase == .active)
            #if os(watchOS)
            ownedObserver.sceneChanged(String(describing: phase), background: phase == .background)
            #endif
            if phase == .background {
                ownedObserver.controlBackgrounded()
                showWake = false
            }
            #if os(iOS)
            if phase == .active {
                Task { await library.refresh() }
            }
            #endif
        }
        .onChange(of: reduceMotion, initial: true) { _, reduced in
            if reduced { showWake = false }
        }
        .background(Palette.background.ignoresSafeArea())
        .task {
            #if os(watchOS)
            WatchPairingLink.shared.activate()
            #else
            if UIDevice.current.userInterfaceIdiom == .phone {
                WatchPairingLink.shared.activate()
                await ownedObserver.liveActivity.removeOrphans()
            }
            #endif
        }
        #if os(watchOS)
        .sheet(isPresented: $showingWatchSettings) {
            WatchServerSettings(link: .shared, observer: ownedObserver)
                .environment(ownedObserver)
        }
        #else
        .sheet(item: $pairing) { presentation in
            PullPairingView(library: library, step: presentation.step) {
                tab = .pull
                padTab = .shots
            }
        }
        .onOpenURL { url in
            guard let request = PullWebAPI.pairingLink(url), pairing == nil,
                  !ownedObserver.controlExecution, !brew.busy else { return }
            showWake = false
            presentPairing(.confirm(request))
        }
        .onChange(of: library.sessionID) { _, _ in
            selectedWebShot = nil
            padShotPath = []
            tab = .pull
            padTab = .shots
            selectedBean = nil
        }
        .task(id: library.sessionID) {
            await library.refresh()
        }
        .onChange(of: ownedObserver.outbox.lastUpload) { _, receipt in
            guard let receipt, receipt.origin == library.credential?.origin,
                  receipt.deviceID == library.credential?.deviceID else { return }
            Task { await library.refreshAfterShotUpload() }
        }
        #endif
    }

    #if os(watchOS)
    private var watchScreen: some View {
        NavigationStack { watchControls }
    }

    /// A run keeps its mode on screen even if the phone switched.
    private var watchMode: PullMode {
        if brew.busy { return .brew }
        if ownedObserver.pullScreenBusy { return .pull }
        return PullModeStore.shared.mode
    }

    private func openWatchSettings() {
        if !ownedObserver.controlExecution && !ownedObserver.controlBusy && !brew.busy {
            showingWatchSettings = true
        }
    }

    /// A brew running on the iPhone, while this watch runs nothing itself.
    private var phoneBrew: BrewMirror? {
        guard let mirror = WatchPairingLink.shared.brewMirror, mirror.live(), mirror.sentAt != expiredMirror,
              !brew.busy, !ownedObserver.pullScreenBusy else { return nil }
        return mirror
    }

    @ViewBuilder private var watchModeScreen: some View {
        let credential = WatchPairingLink.shared.inbox.credential
        let visible = !showingWatchSettings && !wakeVisible
        if let phoneBrew {
            BrewMirrorScreen(mirror: phoneBrew)
        } else {
            watchOwnScreen(credential: credential, visible: visible)
        }
    }

    @ViewBuilder private func watchOwnScreen(credential: PullWebCredential?, visible: Bool) -> some View {
        switch watchMode {
        case .pull:
            OwnedPullControls(observer: ownedObserver, credential: credential,
                              beans: WebBean.carousel(watchBeans, mode: .pull), visible: visible,
                              openSettings: openWatchSettings)
        case .brew:
            BrewControls(brew: brew, observer: ownedObserver, credential: credential,
                         beans: WebBean.carousel(watchBeans, mode: .brew), visible: visible,
                         openSettings: openWatchSettings)
        }
    }

    private var watchControls: some View {
        watchModeScreen
            .toolbar {
                // Each mode's screen puts the gear top leading; the mode
                // glyph top trailing toggles Pull and Brew (design/watchos.md
                // "Modes"). It hides with the bar while a run is on screen.
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        let next: PullMode = watchMode == .pull ? .brew : .pull
                        PullModeStore.shared.set(next)
                        WKInterfaceDevice.current().play(.click)
                    } label: {
                        PullModeGlyph(mode: watchMode, size: 18)
                    }
                    .disabled(ownedObserver.pullScreenBusy || brew.busy || phoneBrew != nil)
                    .accessibilityLabel(watchMode == .pull ? "Pull mode" : "Brew mode")
                    .accessibilityHint(watchMode == .pull ? "Switch to Brew" : "Switch to Pull")
                }
            }
            // A phone brew that stops sending (the phone app quit) goes away.
            .task(id: WatchPairingLink.shared.brewMirror?.sentAt) {
                guard let mirror = WatchPairingLink.shared.brewMirror, mirror.phase == .running else { return }
                let quiet = min(mirror.sentAt.addingTimeInterval(300), mirror.startedAt.addingTimeInterval(3600))
                do { try await Task.sleep(for: .seconds(max(0, quiet.timeIntervalSinceNow))) } catch { return }
                expiredMirror = mirror.sentAt
            }
            .task(id: WatchPairingLink.shared.inbox.credential) {
                guard let credential = WatchPairingLink.shared.inbox.credential else {
                    watchBeans = []
                    watchBeanCache = Data()
                    return
                }
                let cache = try? JSONDecoder().decode(WatchBeanCache.self, from: watchBeanCache)
                watchBeans = cache?.origin == credential.origin && cache?.deviceID == credential.deviceID
                    ? cache?.beans ?? [] : []
            }
            // Restarts whenever the app turns active (wrist raised, opened):
            // reads the bags at once, then every minute while it stays so.
            .task(id: WatchBeanRefresh(credential: WatchPairingLink.shared.inbox.credential,
                                       active: scenePhase == .active && !showingWatchSettings)) {
                guard let credential = WatchPairingLink.shared.inbox.credential,
                      scenePhase == .active, !showingWatchSettings else { return }
                while !Task.isCancelled {
                    do {
                        let beans = try await PullWebAPI.activeBeans(credential)
                        guard !Task.isCancelled else { return }
                        watchBeans = beans
                        watchBeanCache = (try? JSONEncoder().encode(WatchBeanCache(
                            origin: credential.origin, deviceID: credential.deviceID, beans: beans))) ?? Data()
                    } catch {
                        print("Pull watch: reading the bags failed: \(error)")
                    }
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
    }

    private struct WatchBeanRefresh: Equatable {
        let credential: PullWebCredential?
        let active: Bool
    }
    #endif

    #if os(iOS)
    private var onboarding: some View {
        GeometryReader { geometry in
            ScrollView {
                onboardingContent
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
    }

    private var onboardingContent: some View {
        VStack(spacing: 24) {
            PullPromptMark(outline: Palette.text, height: 58)
            Text("PULL").font(.title2).tracking(6).accessibilityAddTraits(.isHeader)
            if let error = library.error {
                Text(error).font(.footnote).foregroundStyle(Palette.muted)
            }
            PullPairingChoices(select: presentPairing)
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }

    private var compactTabs: some View {
        TabView(selection: $tab) {
            // Outline icons, filled when selected (the sliders fill their knobs).
            Tab(PullModeStore.shared.mode.title, image: pullTabImage(selected: tab == .pull), value: PullTab.pull) {
                pullContent(visible: tab == .pull)
            }
            Tab("Beans", image: tab == .beans ? "BeanBagFill" : "BeanBag", value: PullTab.beans) { beansContent }
            Tab(value: PullTab.shots) { historyContent } label: { shotsTabLabel(selected: tab == .shots) }
            Tab("Stats", image: tab == .stats ? "StatsBarsFill" : "StatsBars", value: PullTab.stats) { statsContent }
            Tab("Settings", image: tab == .settings ? "SettingsSlidersFill" : "SettingsSliders", value: PullTab.settings) { settingsContent }
        }
        .sensoryFeedback(.selection, trigger: tab)
    }

    /// The tab bar fills SF Symbols by itself, which kept the drop filled
    /// when not selected; the outline is asked for explicitly here.
    private func shotsTabLabel(selected: Bool) -> some View {
        Label("Brews", systemImage: selected ? "drop.fill" : "drop")
            .environment(\.symbolVariants, .none)
    }

    /// The first tab follows the mode: the drop (filled when selected) or
    /// the dripper, which has no hollow variant.
    private func pullTabImage(selected: Bool) -> String {
        PullModeStore.shared.mode == .brew ? "BrewTabMark" : selected ? "PullTabMarkFill" : "PullTabMark"
    }

    private var settingsContent: some View {
        NavigationStack {
            PullSettingsView(library: library, select: presentPairing)
        }
        .id(library.sessionID)
        .environment(ownedObserver)
    }

    private func pullContent(visible: Bool) -> some View {
        PullModeContainer(library: library, observer: ownedObserver, brew: brew,
                          visible: !wakeVisible && pairing == nil && visible)
    }

    private var beansContent: some View {
        WebBeansView(library: library)
    }

    private var statsContent: some View {
        NavigationStack {
            WebStatsView(library: library)
        }
        .id(library.sessionID)
    }

    private var historyContent: some View {
        NavigationStack {
            WebShotList(library: library)
        }
        .id(library.sessionID)
    }

    private func presentPairing(_ step: PullPairingStep) {
        pairing = PullPairingPresentation(step: step)
    }

    /// The Pull column stays on the left in every tab (design/ipados.md);
    /// Shots, Beans, Stats and Settings share the rest under the system tab bar.
    private func padLayout(wide: Bool) -> some View {
        HStack(spacing: 0) {
            pullContent(visible: true).frame(width: 375)
                .focusable()
                .focusEffectDisabled()
                .focused($padFocus, equals: .pull)
            Palette.line.frame(width: 1).ignoresSafeArea()
            TabView(selection: $padTab) {
                Tab(value: PadTab.shots) { padShotsArea(wide: wide) } label: { shotsTabLabel(selected: padTab == .shots) }
                Tab("Beans", image: padTab == .beans ? "BeanBagFill" : "BeanBag", value: PadTab.beans) { padBeansArea(wide: wide) }
                Tab("Stats", image: padTab == .stats ? "StatsBarsFill" : "StatsBars", value: PadTab.stats) { statsContent }
                Tab("Settings", image: padTab == .settings ? "SettingsSlidersFill" : "SettingsSliders", value: PadTab.settings) { settingsContent }
            }
        }
        .background {
            // Keyboard: ⌘1 the Pull column, ⌘2 Brews, ⌘3 Beans, ⌘4 Stats, ⌘, Settings.
            Group {
                Button("Pull") { padFocus = .pull }.keyboardShortcut("1", modifiers: .command)
                Button("Brews") { padTab = .shots; padFocus = .shots }.keyboardShortcut("2", modifiers: .command)
                Button("Beans") { padTab = .beans }.keyboardShortcut("3", modifiers: .command)
                Button("Stats") { padTab = .stats }.keyboardShortcut("4", modifiers: .command)
                Button("Settings") { padTab = .settings }.keyboardShortcut(",", modifiers: .command)
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onChange(of: library.snapshot?.shots.first?.id, initial: true) { _, _ in
            keepVisibleShot(wide: wide)
        }
        .onChange(of: library.deletedShotIDs) { _, deleted in
            if let selectedWebShot, deleted.contains(selectedWebShot) {
                self.selectedWebShot = library.snapshot?.shots.first(where: { !deleted.contains($0.id) })?.id
            }
            padShotPath.removeAll(where: deleted.contains)
        }
        .onChange(of: wide, initial: true) { _, wide in
            wideHistory = wide
            keepVisibleShot(wide: wide)
        }
    }

    @ViewBuilder private func padShotsArea(wide: Bool) -> some View {
        if wide {
            HStack(spacing: 0) {
                NavigationStack { padShots(wide: true) }
                    .frame(width: 340)
                    .id(library.sessionID)
                Palette.line.frame(width: 1).ignoresSafeArea()
                NavigationStack { webDetail }
                    .id(selectedWebShot ?? library.snapshot?.shots.first?.id)
                    .id(library.sessionID)
            }
        } else {
            NavigationStack(path: $padShotPath) {
                padShots(wide: false)
                    .navigationDestination(for: String.self) { id in
                        if let shot = library.snapshot?.shots.first(where: { $0.id == id }) {
                            WebHistoryDetail(library: library, summary: shot, embedded: true).id(shot.id)
                        } else {
                            emptyDetail("Select a brew")
                        }
                    }
            }
            .id(library.sessionID)
        }
    }

    @ViewBuilder private func padBeansArea(wide: Bool) -> some View {
        if wide {
            HStack(spacing: 0) {
                NavigationStack {
                    WebBeansView(library: library, selectedID: selectedBean?.id) { selectedBean = $0 }
                }
                .frame(width: 340)
                .id(library.sessionID)
                Palette.line.frame(width: 1).ignoresSafeArea()
                NavigationStack {
                    if let bean = selectedBean {
                        WebBeanDetail(library: library, summary: bean)
                    } else {
                        emptyDetail("Select a bean")
                    }
                }
                .id(selectedBean?.id)
                .id(library.sessionID)
            }
        } else {
            beansContent
        }
    }

    private func keepVisibleShot(wide: Bool) {
        guard wide, selectedWebShot == nil, let first = library.snapshot?.shots.first else { return }
        selectedWebShot = first.id
        padShotPath = [first.id]
    }

    private func padShots(wide: Bool) -> some View {
        WebShotList(library: library, selectedID: selectedWebShot ?? (wide ? library.snapshot?.shots.first?.id : nil)) {
            selectedWebShot = $0.id
            padShotPath = [$0.id]
        }
        .focusable()
        .focused($padFocus, equals: .shots)
        .onKeyPress(.upArrow) { stepPadShot(-1, wide: wide) }
        .onKeyPress(.downArrow) { stepPadShot(1, wide: wide) }
        .onKeyPress(.return) {
            guard !wide, let selectedWebShot, padShotPath.isEmpty else { return .ignored }
            padShotPath = [selectedWebShot]
            return .handled
        }
    }

    private func stepPadShot(_ step: Int, wide: Bool) -> KeyPress.Result {
        guard let shots = library.snapshot?.shots, !shots.isEmpty else { return .ignored }
        let current = shots.firstIndex { $0.id == selectedWebShot } ?? (wide ? 0 : (step > 0 ? -1 : shots.count))
        let shot = shots[min(max(current + step, 0), shots.count - 1)]
        selectedWebShot = shot.id
        if wide { padShotPath = [shot.id] }
        return .handled
    }

    @ViewBuilder private var webDetail: some View {
        if let shots = library.snapshot?.shots,
           let shot = shots.first(where: { $0.id == selectedWebShot }) ?? shots.first {
            WebHistoryDetail(library: library, summary: shot, embedded: true).id(shot.id)
        } else { emptyDetail("Select a brew") }
    }

    private func emptyDetail(_ text: String) -> some View {
        Text(text).foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
    }
    #endif
}
