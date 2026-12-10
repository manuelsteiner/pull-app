import SwiftUI

@main
struct PullApp: App {
    #if os(iOS)
    @AppStorage("pullAppearance") private var appearance = PullAppearance.system
    #endif

    var body: some Scene {
        WindowGroup {
            PullRoot()
                #if os(watchOS)
                .environment(\.colorScheme, .dark)
                .tint(Palette.watchControl)
                #else
                .tint(Palette.text)
                .foregroundStyle(Palette.text)
                .preferredColorScheme(appearance.colorScheme)
                #endif
        }
    }
}

private struct PullRoot: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showWake = true
    @State private var ownedObserver = ShotStopperObserver()

    #if os(watchOS)
    @State private var watchBeans: [WebBean] = []
    @AppStorage("watchBeanCache") private var watchBeanCache = Data()

    private struct WatchBeanCache: Codable {
        let origin: URL
        let deviceID: String
        let beans: [WebBean]
    }
    @State private var showingWatchSettings = false
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var library = PullWebLibrary()
    @State private var tab = PullTab.pull
    @State private var padDestination = PadDestination.library
    @State private var selectedWebShot: String?
    @State private var padShotPath: [String] = []
    @State private var wideHistory = false
    @FocusState private var padFocus: PadFocus?
    @State private var pairing: PullPairingPresentation?

    private enum PullTab: Hashable { case pull, beans, shots, settings }
    private enum PadDestination: Hashable { case library, beans, settings }
    private enum PadFocus: Hashable { case pull, shots }
    #endif

    private var wakeVisible: Bool { showWake && !ownedObserver.controlExecution && !reduceMotion }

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
                padDestination = .library
            }
        }
        .onOpenURL { url in
            guard let request = PullWebAPI.pairingLink(url), pairing == nil,
                  !ownedObserver.controlExecution else { return }
            showWake = false
            presentPairing(.confirm(request))
        }
        .onChange(of: library.sessionID) { _, _ in
            selectedWebShot = nil
            padShotPath = []
            tab = .pull
            padDestination = .library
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
        OwnedPullControls(observer: ownedObserver, credential: WatchPairingLink.shared.inbox.credential,
                          beans: watchBeans, visible: !showingWatchSettings && !wakeVisible,
                          openSettings: {
                              if !ownedObserver.controlExecution && !ownedObserver.controlBusy {
                                  showingWatchSettings = true
                              }
                          })
            .task(id: WatchPairingLink.shared.inbox.credential) {
                guard let credential = WatchPairingLink.shared.inbox.credential else {
                    watchBeans = []
                    watchBeanCache = Data()
                    return
                }
                let cache = try? JSONDecoder().decode(WatchBeanCache.self, from: watchBeanCache)
                watchBeans = cache?.origin == credential.origin && cache?.deviceID == credential.deviceID
                    ? cache?.beans ?? [] : []
                while !Task.isCancelled {
                    if scenePhase == .active, !showingWatchSettings,
                       let beans = try? await PullWebAPI.activeBeans(credential), !Task.isCancelled {
                        watchBeans = beans
                        watchBeanCache = (try? JSONEncoder().encode(WatchBeanCache(
                            origin: credential.origin, deviceID: credential.deviceID, beans: beans))) ?? Data()
                    }
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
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

    @ViewBuilder private var compactTabs: some View {
        if #available(iOS 26, *) {
            TabView(selection: $tab) {
                Tab("Pull", image: "PullTabMark", value: PullTab.pull) { pullContent(visible: tab == .pull) }
                Tab("Beans", image: "BeanBag", value: PullTab.beans) { beansContent }
                Tab("Shots", systemImage: "drop", value: PullTab.shots) { historyContent }
                Tab("Settings", systemImage: "slider.horizontal.3", value: PullTab.settings) { settingsContent }
            }
        } else {
            TabView(selection: $tab) {
                pullContent(visible: tab == .pull).tabItem { Label("Pull", image: "PullTabMark") }.tag(PullTab.pull)
                beansContent.tabItem { Label("Beans", image: "BeanBag") }.tag(PullTab.beans)
                historyContent.tabItem { Label("Shots", systemImage: "drop") }.tag(PullTab.shots)
                settingsContent.tabItem { Label("Settings", systemImage: "slider.horizontal.3") }.tag(PullTab.settings)
            }
        }
    }

    private var settingsContent: some View {
        NavigationStack {
            PullSettingsView(library: library, select: presentPairing)
        }
        .id(library.sessionID)
        .environment(ownedObserver)
    }

    private func pullContent(visible: Bool) -> some View {
        WebPullView(library: library, ownedObserver: ownedObserver,
                    visible: !wakeVisible && pairing == nil && visible)
    }

    private var beansContent: some View {
        WebBeansView(library: library)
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

    private func padLayout(wide: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                padNavigation("Pull", destination: .library, focus: .pull)
                    .keyboardShortcut("1", modifiers: .command)
                padNavigation("Shots", destination: .library, focus: .shots)
                    .keyboardShortcut("2", modifiers: .command)
                padNavigation("Beans", destination: .beans)
                    .keyboardShortcut("3", modifiers: .command)
                padNavigation("Settings", destination: .settings)
                    .disabled(padDestination != .settings && ownedObserver.controlExecution)
            }
            .padding(12)
            if padDestination == .settings { settingsContent }
            else { columns(wide: wide) }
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
    }

    private func padNavigation(_ title: String, destination: PadDestination, focus: PadFocus? = nil) -> some View {
        let active = padDestination == destination && (focus == nil || focus == padFocus)
        return Button {
            padDestination = destination
            if focus == .shots, !wideHistory { padShotPath.removeAll() }
            padFocus = focus
        } label: {
            Text(title)
                .font(.subheadline.weight(active ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(active ? Palette.line.opacity(0.55) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func columns(wide: Bool) -> some View {
        HStack(spacing: 0) {
            pullContent(visible: true).frame(width: 375)
                .focusable()
                .focusEffectDisabled()
                .focused($padFocus, equals: .pull)
            Palette.line.frame(width: 1)
            if padDestination == .beans {
                beansContent
            } else if wide {
                NavigationStack { padShots(wide: true) }
                    .frame(width: 320)
                    .id(library.sessionID)
                Palette.line.frame(width: 1)
                NavigationStack { webDetail }
                    .id(selectedWebShot ?? library.snapshot?.shots.first?.id)
                    .id(library.sessionID)
            } else {
                NavigationStack(path: $padShotPath) {
                    padShots(wide: false)
                        .navigationDestination(for: String.self) { id in
                            if let shot = library.snapshot?.shots.first(where: { $0.id == id }) {
                                WebShotDetail(library: library, summary: shot, embedded: true).id(shot.id)
                            } else {
                                emptyDetail
                            }
                        }
                }
                .id(library.sessionID)
            }
        }
        .onChange(of: wide, initial: true) { _, wide in
            wideHistory = wide
            keepVisibleShot(wide: wide)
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
            WebShotDetail(library: library, summary: shot, embedded: true).id(shot.id)
        } else { emptyDetail }
    }

    private var emptyDetail: some View {
        Text("Select a shot").foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    #endif
}
