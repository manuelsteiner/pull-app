import SwiftUI
#if os(watchOS)
import WatchKit
#endif

/// Brew mode's screen, next to OwnedPullControls (design/README.md
/// "Modes"): ready (the bag, the dose, the brewer and recipe), armed
/// (start on the first pour), running (the time big, the weight under it,
/// the recipe step), done (the record, its curve, a rating and note).
struct BrewControls: View {
    let brew: BrewController
    let observer: ShotStopperObserver
    let credential: PullWebCredential?
    var beans: [WebBean] = []
    var visible = true
    #if os(watchOS)
    var openSettings: (() -> Void)? = nil
    #endif

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("brewLocalBeanSelections") private var storedSelections: Data = Data()
    @AppStorage("brewLocalBeanSelectionTimes") private var storedSelectionTimes: Data = Data()
    #if os(watchOS)
    @Environment(\.isLuminanceReduced) private var dimmed
    private let metricSize: CGFloat = 46
    @State private var doseTapArea: CGRect = .null
    #else
    private let dimmed = false
    private let metricSize: CGFloat = 86
    #endif
    @State private var editingSetup = false
    @State private var doneShownAt: Date?
    /// The status row's issues, as in Pull (PullReadyIssues).
    @State private var readyIssues = PullReadyIssues()
    /// The server didn't answer Pull's 10 s check (PullServerReach).
    @State private var serverOfflineFor: PullWebCredential?
    /// The bag over the dose while the carousel moves, as in Pull (PullReadyBag).
    @State private var readyBag = PullReadyBag()
    #if os(watchOS)
    @State private var draggingBeans = false
    #else
    @GestureState private var draggingBeans = false
    #endif
    @State private var confirming: Command?
    /// The kettle's line was tapped: Heat (or Switch off) asks first.
    @State private var confirmingKettle = false
    #if os(watchOS)
    /// The bottom row, where a tap on the kettle's line asks to heat or switch off.
    @State private var actionRowArea: CGRect = .null
    #endif
    /// The hold (or the watch's double tap) sent Heat: "Heating" and no start
    /// until a reading shows it on, or it failed, or 10 s passed.
    @State private var heatSentAt: Date?

    private enum Command { case start, stop, disarm }

    private struct Visit: Equatable {
        let active: Bool
        let device: PullWebCredential?
    }

    private var visit: Visit { Visit(active: visible && scenePhase == .active, device: credential) }

    // MARK: The bag

    private var selectionKey: String? { credential.map { "\($0.origin.absoluteString) \($0.deviceID)" } }

    private var selections: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: storedSelections)) ?? [:]
    }

    private var selectionTimes: [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: storedSelectionTimes)) ?? [:]
    }

    /// The picked bag, unless a brew was made later (then that bag); else
    /// `WebBean.carouselStart` for Brew.
    private var index: Int {
        guard let selectionKey, let id = selections[selectionKey],
              let picked = beans.firstIndex(where: { $0.id == id }) else { return WebBean.carouselStart(beans, mode: .brew) }
        if let last = WebBean.lastUsed(beans, mode: .brew), let brewedAt = beans[last].lastBrewedAt,
           Double(brewedAt) > selectionTimes[selectionKey] ?? 0 { return last }
        return picked
    }

    private var bean: WebBean? { beans.isEmpty ? nil : beans[min(index, beans.count - 1)] }

    private func select(_ position: Int) {
        guard !brew.busy, let selectionKey, beans.indices.contains(position), position != index else { return }
        var updated = selections
        updated[selectionKey] = beans[position].id
        var times = selectionTimes
        times[selectionKey] = Date.now.timeIntervalSince1970
        if let data = try? JSONEncoder().encode(updated), let timeData = try? JSONEncoder().encode(times) {
            readyBag.select(bagVisit(for: beans[position]), bean: beans[position])
            storedSelectionTimes = timeData
            storedSelections = data
        }
    }

    private var bagVisit: PullReadyBagVisit? { bagVisit(for: bean) }

    private func bagVisit(for bean: WebBean?) -> PullReadyBagVisit? {
        PullReadyBag.visit(for: bean, credential: credential, active: visit.active && !reduceMotion && !dimmed)
    }

    private var beanPaging: Bool { readyBag.paging(dragging: draggingBeans) }

    private func readyArtwork(for bean: WebBean?) -> PullReadyBag.Bag? {
        readyBag.artwork(for: bean, entry: bagVisit(for: bean), current: bagVisit, paging: beanPaging)
    }

    /// The bags near the one on screen first, as in Pull.
    private var artworkRoster: [BeanArtworkKey] {
        guard visible, let origin = credential?.origin else { return [] }
        return beans.compactMap { BeanArtworkKey(bean: $0, origin: origin) }
    }

    /// A tap on the dose: the bag shows the dose at once, as in Pull; on the
    /// dose, the next brew's setup.
    private func tapDose() {
        guard !beanPaging else { return }
        if let bag = readyArtwork(for: bean) {
            readyBag.skip(bag)
        } else {
            readyBag.markSkipped(bagVisit)
            editDose()
        }
    }

    private var context: BrewController.ReadyContext? {
        credential.map { .init(credential: $0, beanID: bean?.id, beanName: bean?.name) }
    }

    /// The chosen smart kettle still heats: the start waits, as Pull's waits
    /// for the Micra. A brew already running or armed is never affected.
    private var kettleHeats: Bool { brew.smartKettle.map { brew.kettle.heats($0.id) } ?? false }

    /// A Heat on its way, or sent and no reading shows it yet.
    private var heatWaiting: Bool {
        KettleText.heatWaiting(switching: brew.kettle.switching, switchingOn: brew.kettle.switchingOn,
                               heatSent: heatSentAt != nil)
    }

    /// What the hold, the watch's double tap and VoiceOver do now
    /// (`KettleText.primary`): heat an off smart kettle, start, or nothing.
    private var primary: KettleText.Primary {
        let smart = brew.smartKettle
        return KettleText.primary(brew.kettle.status(for: smart?.id), smart: smart != nil, heating: kettleHeats,
                                  waiting: heatWaiting,
                                  ready: visit.active && !dimmed && credential != nil && brew.screen == .ready)
    }

    private var canStart: Bool { primary == .start }
    private var canHeat: Bool { primary == .heat }
    private var canStop: Bool { visit.active && !dimmed && (brew.screen == .running || brew.screen == .armed) }

    // MARK: Body

    var body: some View {
        content
            .multilineTextAlignment(.center)
            .foregroundStyle(dimmed ? Palette.muted : Palette.text)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
            .environment(\.pullAccent, Palette.straw)
            // Straw is lighter than Crema: 26 % and 19 % keep the text on the
            // filled hold at Pull's contrast (design/README.md "Hold fill").
            .environment(\.pullHoldFill, (0.26, 0.19))
            #if os(watchOS)
            .toolbarVisibility(openSettings != nil && brew.screen == .ready ? .visible : .hidden, for: .navigationBar)
            #endif
            .task(id: visit) { await brew.maintainScale(active: visit.active) }
            // The server check Pull's ready screen makes: at once, then every 10 s.
            .task(id: Visit(active: visit.active && !dimmed, device: credential)) {
                guard visit.active, !dimmed, let device = credential else { return }
                while !Task.isCancelled {
                    guard let offline = try? await PullServerReach.probe(device) else { return }
                    if credential == device { serverOfflineFor = offline ? device : nil }
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                }
            }
            .onChange(of: issues, initial: true) { _, current in
                guard visit.active, !dimmed, brew.screen == .ready else { return }
                readyIssues.update(current, waterBack: false)?.play()
            }
            .pullReadyIssueTimers(readyIssues)
            .onChange(of: visit.active) { _, active in
                readyIssues.activeChanged(active, current: issues)
            }
            .onChange(of: credential) { _, _ in serverOfflineFor = nil }
            #if os(iOS)
            // Brewers or recipes changed in Settings: the pickers show it at once.
            .onReceive(NotificationCenter.default.publisher(for: .pullGearChanged)) { _ in
                guard let credential else { return }
                Task { await brew.loadLists(credential) }
            }
            #endif
            .onDisappear { readyIssues.reset() }
            .task(id: visit) {
                guard visit.active, let device = visit.device else { return }
                await brew.loadLists(device)
                while !Task.isCancelled {
                    await brew.outbox.flush(device)
                    // Shots queued while in Brew mode go up too.
                    await observer.outbox.flush(device)
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                }
            }
            // The chosen smart kettle, live while the ready screen shows
            // (the server caches a reading 1.5 s); nothing for a plain one.
            .task(id: KettleWatch(device: credential, kettleID: brew.smartKettle?.id,
                                  active: visit.active && !dimmed && brew.screen == .ready)) {
                guard visit.active, !dimmed, brew.screen == .ready, let credential,
                      let id = brew.smartKettle?.id else { return }
                #if os(watchOS)
                await brew.kettle.poll(credential, id: id, every: .seconds(3))
                #else
                await brew.kettle.poll(credential, id: id)
                #endif
            }
            .task(id: DefaultsRequest(device: credential, beanID: bean?.id, active: visit.active,
                                      stale: brew.defaultsFor == nil)) {
                guard visit.active, let credential else { return }
                await brew.loadDefaults(credential, beanID: bean?.id)
            }
            // The last brew like the next one, ready for the done screen's
            // difference before the brew ends (as a shot's last time on the bag).
            .task(id: ComparisonRequest(key: credential.map { brew.comparisonKey($0, beanID: bean?.id) },
                                        ready: visit.active && brew.screen == .ready)) {
                guard visit.active, brew.screen == .ready, let credential else { return }
                await brew.loadPrevious(brew.comparisonKey(credential, beanID: bean?.id))
            }
            .onChange(of: context?.beanID, initial: true) { _, _ in brew.readyContext = canStart ? context : nil }
            .onChange(of: canStart) { _, _ in brew.readyContext = canStart ? context : nil }
            // A Heat from the hold: done once a reading shows the kettle on, and
            // never longer than 10 s (still off: "hold to heat" again).
            .onChange(of: brew.kettle.status(for: brew.smartKettle?.id)?.isOn) { _, on in
                if on == true { heatSentAt = nil }
                brew.kettleReported(on: on)
            }
            .onChange(of: brew.smartKettle?.id) { _, _ in heatSentAt = nil }
            .task(id: heatSentAt) {
                guard heatSentAt != nil else { return }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                heatSentAt = nil
            }
            // Heated: the hold prompt is back, with Pull's ready haptic.
            .onChange(of: kettleHeats) { heated, heats in
                guard visit.active, !dimmed, brew.screen == .ready,
                      KettleText.becameReady(wasHeating: heated, heats: heats,
                                             state: brew.kettle.status(for: brew.smartKettle?.id)?.state) else { return }
                PullCue.success.play()
            }
            .onChange(of: brew.screen, initial: true) { previous, screen in
                if screen == .done, previous != .done || doneShownAt == nil { doneShownAt = .now }
                if screen == .ready { doneShownAt = nil }
                if screen != .ready { editingSetup = false }
                if previous == .armed, screen == .ready, brew.message != nil { BrewHaptics.play(.warning) }
            }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
                Button(confirmTitle) { if let confirming { perform(confirming) } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(kettleAction?.title ?? "", isPresented: $confirmingKettle, titleVisibility: .hidden) {
                if let action = kettleAction {
                    Button(action.title) { performKettle(on: action.on) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $editingSetup) {
                #if os(iOS)
                BrewSetupSheet(brew: brew, credential: credential)
                #else
                BrewWatchSetupSheet(brew: brew, credential: credential, beanID: bean?.id)
                #endif
            }
    }

    private struct ComparisonRequest: Equatable {
        let key: BrewController.ComparisonKey?
        let ready: Bool
    }

    private struct KettleWatch: Equatable {
        let device: PullWebCredential?
        let kettleID: String?
        let active: Bool
    }

    private struct DefaultsRequest: Equatable {
        let device: PullWebCredential?
        let beanID: String?
        let active: Bool
        /// After a brew: the carry-over now includes it.
        let stale: Bool
    }

    private var confirmTitle: String {
        switch confirming {
        case .start: canHeat ? heatTitle : brew.startOnPour && brew.scale.connected ? "Start on first pour?" : "Start brew?"
        case .stop: "Stop brew?"
        case .disarm: "Cancel brew?"
        case nil: ""
        }
    }

    private func perform(_ command: Command) {
        switch command {
        case .start:
            switch primary {
            case .heat: heatNow()
            case .start:
                guard let context else { return }
                brew.hold(context)
            case .nothing: return
            }
        case .stop:
            guard canStop else { return }
            brew.stop()
        case .disarm:
            brew.disarm()
        }
    }

    @ViewBuilder private var content: some View {
        switch brew.screen {
        case .ready: readyScreen
        case .armed: armedScreen
        case .running: runningScreen
        case .done: doneScreen
        }
    }

    // MARK: Ready

    private var holdLabel: String {
        if canHeat { return "Kettle is off, hold to heat" }
        return brew.startOnPour && brew.scale.connected ? "Hold to arm" : "Hold to brew"
    }

    /// "Heat to 93°": what VoiceOver says the hold does with the kettle off.
    private var heatTitle: String { kettleAction?.title ?? "Heat" }

    /// The hold's name for VoiceOver.
    private var holdAccessibility: String { canHeat ? heatTitle : holdLabel }

    private var readyScreen: some View {
        controls(.start, enabled: canStart || canHeat, idleLabel: holdLabel) {
            #if os(watchOS)
            // The same layout as Pull's ready screen (WatchReadyLayout).
            VStack(spacing: 0) {
                if openSettings != nil {
                    WatchReadyHeader { statusRow }
                }
                carousel
            }
            #else
            // The same rows as Pull's ready screen (PhoneReadyLayout).
            VStack(spacing: 3) {
                statusRow.frame(height: PhoneReadyLayout.statusHeight, alignment: .top)
                Spacer(minLength: 0)
                carousel
                chips.padding(.top, PhoneReadyLayout.extrasTop)
                Spacer(minLength: 0)
            }
            #endif
        }
        #if os(watchOS)
        .offset(y: openSettings == nil ? 0 : -WatchReadyLayout.toolbarDrop)
        .toolbar {
            if let openSettings {
                ToolbarItem(placement: .topBarLeading) {
                    WatchSettingsButton(dimmed: dimmed, action: openSettings)
                }
            }
        }
        #endif
        .accessibilityIdentifier("brew-ready")
        .pullReadyBag(readyBag, entry: bagVisit, dragging: draggingBeans) {
            PullReadyBag.Inputs(entry: bagVisit, bean: bean, paging: beanPaging)
        }
        .onChange(of: artworkRoster, initial: true) { _, roster in
            guard !roster.isEmpty else { return }
            PullReadyBag.preload(beans, index: index, origin: credential?.origin)
        }
        .onDisappear {
            readyBag.reset()
            #if os(watchOS)
            draggingBeans = false
            #endif
        }
    }

    @ViewBuilder private var carousel: some View {
        #if os(watchOS)
        let content = WatchReadyCarousel {
            card(bean)
        } dots: {
            if beans.count > 1 { dots }
        }
        if beans.count > 1 && visit.active && !dimmed && !editingSetup {
            content.focusable()
                .focusEffectDisabled()
                .digitalCrownRotation(detent: Binding(get: { index }, set: { select($0) }),
                                      from: 0, through: beans.count - 1, by: 1,
                                      isContinuous: false, isHapticFeedbackEnabled: true)
        } else {
            content
        }
        #else
        VStack(spacing: 10) {
            if beans.count > 1 {
                TabView(selection: Binding(get: { index }, set: { select($0) })) {
                    ForEach(beans.indices, id: \.self) { position in
                        card(beans[position]).tag(position)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .simultaneousGesture(DragGesture(minimumDistance: 10).updating($draggingBeans) { drag, state, _ in
                    state = abs(drag.translation.width) > abs(drag.translation.height)
                })
                .frame(height: 230)
                dots
            } else {
                card(bean)
            }
        }
        #endif
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(max(0, min(index - 3, beans.count - 7))..<min(beans.count, max(7, index + 4)), id: \.self) { position in
                Circle().fill(position == index ? Palette.straw : Palette.muted.opacity(0.45))
                    .frame(width: 4, height: 4)
            }
        }
        .accessibilityLabel("Bean \(index + 1) of \(beans.count)")
    }

    #if os(watchOS)
    /// Pull's card with the dose in place of the target (WatchReadyCard).
    private func card(_ shown: WebBean?) -> some View {
        let setup = brew.setup
        return WatchReadyCard(name: shown?.name ?? "Brew", origin: shown?.origin) {
            doseButton(shown, setup: setup, size: WatchReadyLayout.metrics.gramsSize)
                .frame(width: WatchReadyLayout.slotWidth)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { doseTapArea = $0 }
        } line: {
            Text(waterLine(setup)).foregroundStyle(Palette.muted)
        }
    }
    #endif

    /// The dose, or the bag over it (as Pull's target): a tap shows the dose,
    /// or opens the next brew's setup.
    private func doseButton(_ shown: WebBean?, setup: BrewSetup, size: CGFloat) -> some View {
        let dose = setup.doseDg.map(brewGrams) ?? "—"
        let bag = readyArtwork(for: shown)
        return Button(action: tapDose) {
            PullReadyTargetSlot(showsBag: bag != nil && bag?.fadeID == nil) {
                if let bag { Image(uiImage: bag.image).resizable().scaledToFit() }
            } grams: {
                PullMetric(value: dose, unit: "g", size: size)
            }
        }
        .buttonStyle(.plain)
        .disabled(!visit.active || dimmed || shown?.id != bean?.id)
        .accessibilityLabel("Dose \(dose) grams")
        .accessibilityHint(bag != nil ? "Show the dose" : "Change the dose, water, brewer and recipe")
    }

    #if os(iOS)
    /// Pull's card with the dose in place of the target (PhoneReadyCard).
    private func card(_ shown: WebBean?) -> some View {
        let setup = brew.setup
        return PhoneReadyCard(name: shown?.name ?? "Brew", origin: shown?.origin) {
            doseButton(shown, setup: setup, size: metricSize + 4)
        } line: {
            Text(waterLine(setup))
        } detail: {
            if let line = setupLine(setup) { Text(line) }
        }
    }
    #endif

    /// "250 g water · 1:16.7".
    private func waterLine(_ setup: BrewSetup) -> String {
        var parts: [String] = []
        if let water = setup.waterDg { parts.append("\(brewWater(water)) g water") }
        if let ratio = setup.ratio { parts.append(brewRatioText(ratio)) }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    /// "grind 22 · 94 °C".
    private func setupLine(_ setup: BrewSetup) -> String? {
        var parts: [String] = []
        if let grind = setup.grind, !grind.isEmpty { parts.append("grind \(grind)") }
        if let temp = setup.waterTempC { parts.append("\(temp.formatted(.number.precision(.fractionLength(0...1)))) °C") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func editDose() {
        guard visit.active, !dimmed, brew.screen == .ready else { return }
        #if os(watchOS)
        WKInterfaceDevice.current().play(.click)
        #endif
        editingSetup = true
    }

    #if os(iOS)
    /// The brewer and the recipe: a tap switches them.
    private var chips: some View {
        HStack(spacing: 8) { gearChips }
        .disabled(!visit.active || brew.busy)
        .sensoryFeedback(.selection, trigger: brew.startOnPour)
    }

    @ViewBuilder private var gearChips: some View {
            Menu {
                ForEach(brew.brewerChoices) { brewer in
                    Button {
                        brew.pinBrewer(brewer, credential: credential, beanID: bean?.id)
                    } label: {
                        if brewer.id == brew.setup.brewerID { Label(brewer.name, systemImage: "checkmark") }
                        else { Text(brewer.name) }
                    }
                }
                if brew.brewers.isEmpty { Text("Add brewers in Settings") }
            } label: {
                chip(brew.brewer?.name ?? BrewMethod.label(brew.setup.method) ?? "Brewer")
            }
            // As listed, on every device: a menu opening upwards keeps its order.
            .menuOrder(.fixed)
            .accessibilityLabel("Brewer")
            Menu {
                Button {
                    brew.pickRecipe(nil, credential: credential)
                } label: {
                    if brew.setup.recipeID == nil { Label("No recipe", systemImage: "checkmark") } else { Text("No recipe") }
                }
                ForEach(brew.recipeChoices) { recipe in
                    Button {
                        brew.pickRecipe(recipe, credential: credential)
                    } label: {
                        if recipe.id == brew.setup.recipeID { Label(recipe.name, systemImage: "checkmark") }
                        else { Text(recipe.name) }
                    }
                }
            } label: {
                chip(brew.recipe?.name ?? (brew.setup.recipeText?.isEmpty == false ? "Recipe" : "No recipe"))
            }
            // "No recipe" first, as on the watch, even when the menu opens upwards.
            .menuOrder(.fixed)
            .accessibilityLabel("Recipe")
            // Start on first pour, one tap from the ready screen (it was only in Next brew).
            Button {
                brew.startOnPour.toggle()
            } label: {
                chip("First pour", systemImage: brew.startOnPour ? "checkmark" : nil, on: brew.startOnPour)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start on first pour")
            .accessibilityValue(brew.startOnPour ? "On" : "Off")
            .accessibilityHint("Hold to arm: the clock starts when the weight rises past 2 g")
    }

    private func chip(_ text: String, systemImage: String? = nil, on: Bool = false) -> some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage).font(.caption2.weight(.semibold)) }
            Text(text)
        }
        .font(.footnote)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background { if on { Capsule().fill(Palette.straw.opacity(0.16)) } }
        .overlay { Capsule().strokeBorder(on ? Palette.straw : Palette.line, lineWidth: 1) }
        .foregroundStyle(Palette.text)
        .contentShape(Capsule())
    }
    #endif

    // MARK: Kettle

    private var kettleAction: (title: String, on: Bool)? { brew.kettleAction }

    private func performKettle(on: Bool) {
        guard brew.screen == .ready else { return }
        #if os(watchOS)
        WKInterfaceDevice.current().play(.click)
        #endif
        brew.powerKettle(on: on, credential: credential)
    }

    /// "Heating 64 → 93 °C" where the hold prompt was, as Pull's
    /// `startActionContext` while the Micra heats: the kettle icon in Straw.
    private var kettleHeatingLabel: some View {
        Label {
            // "Heating" alone from the hold's Heat until a reading takes over.
            Text(kettleHeats ? KettleText.heating(brew.kettle.status(for: brew.smartKettle?.id)) : "Heating")
                .monospacedDigit()
        } icon: {
            // Pull's heating icon is 14 pt tall: the kettle at its height.
            Image("PullKettle").resizable().scaledToFit().frame(height: 14).accessibilityHidden(true)
        }
        .foregroundStyle(Palette.straw)
    }

    /// The kettle's line under the hold pill (iPhone, iPad) when it isn't
    /// heating; nil with a plain kettle or none, and before a reading.
    private var kettleContext: String? {
        guard let kettle = brew.smartKettle else { return nil }
        return KettleText.context(brew.kettle.status(for: kettle.id))
    }

    private var kettleAccessibility: String {
        let status = brew.kettle.status(for: brew.smartKettle?.id)
        return kettleHeats ? KettleText.heating(status) : heatWaiting ? "Heating" : KettleText.context(status) ?? "Kettle"
    }

    /// The kettle's status under the hold pill: iPhone and iPad (the watch
    /// says it in the bottom row itself).
    #if os(iOS)
    private static let kettleInContext = true

    /// "Kettle ready at 93 °C": a tap asks to switch off. The tap
    /// target is 44 pt, reaching below the line, never over the pill.
    @ViewBuilder private func kettleContextLine(_ text: String) -> some View {
        let line = Text(text).foregroundStyle(Palette.muted)
        if let action = kettleAction {
            let reach = 44 - PhoneReadyLayout.contextHeight
            Button { confirmingKettle = true } label: {
                line.padding(.horizontal, 16)
                    .frame(height: PhoneReadyLayout.contextHeight)
                    .padding(.bottom, reach)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!visit.active || dimmed)
            // The line's own height in the layout: the card doesn't move.
            .padding(.bottom, -reach)
            .accessibilityLabel(text)
            .accessibilityHint(action.title)
        } else {
            line
        }
    }
    #else
    private static let kettleInContext = false
    private func kettleContextLine(_ text: String) -> some View { EmptyView() }
    #endif

    /// The hold's (and the double tap's) Heat with the kettle off: no
    /// confirmation (a hold is deliberate), once, and never a brew after it:
    /// the start stays blocked until a reading takes over.
    private func heatNow() {
        guard let credential, let kettle = brew.smartKettle, heatSentAt == nil else { return }
        let sent = Date.now
        heatSentAt = sent
        brew.heatStarted()
        Task {
            let went = await brew.kettle.power(credential, id: kettle.id, on: true)
            if !went { brew.heatFailed(kettleID: kettle.id) }
            if !went, heatSentAt == sent { heatSentAt = nil }
        }
    }

    #if os(watchOS)
    /// A short tap on the bottom row while it heats: Switch off, asked
    /// first. Nothing otherwise: the hold (or double tap) is the action.
    private func tapActionRow() {
        guard visit.active, !dimmed, brew.screen == .ready, credential != nil, brew.message == nil,
              kettleHeats, kettleAction != nil else { return }
        WKInterfaceDevice.current().play(.click)
        confirmingKettle = true
    }
    #endif

    /// Brew's issues: the scale in the ShotStopper's place, and the server.
    /// A scale that is looked for again after failing stays an issue until
    /// it connects, as Pull keeps a ShotStopper that is reconnecting.
    private var issues: Set<PullReadyIssue> {
        var current: Set<PullReadyIssue> = []
        switch brew.scale.state {
        case .failed: current.insert(.scale)
        case .scanning, .connecting:
            if readyIssues.known?.contains(.scale) == true { current.insert(.scale) }
        case .idle, .connected: break
        }
        if credential != nil, serverOfflineFor == credential { current.insert(.server) }
        return current
    }

    /// The same row as Pull's ready screen (PullReadyIssueRow).
    private var statusRow: some View {
        PullReadyIssueRow(issues: issues, model: readyIssues, dimmed: dimmed, identifier: "brew-issues")
    }

    /// Under the hold pill when it can't start, or what the scale is doing.
    @ViewBuilder private var readyContext: some View {
        if credential == nil {
            Text("Pair with Pull Web to brew").foregroundStyle(Palette.muted)
        } else if let message = brew.message {
            Text(message).foregroundStyle(Palette.amber)
        } else if kettleHeats || (heatWaiting && brew.smartKettle != nil) {
            kettleHeatingLabel
        } else if Self.kettleInContext, let kettleContext {
            kettleContextLine(kettleContext)
        } else {
            switch brew.scale.state {
            case .connected:
                Text([brew.scale.model, brew.scale.battery.map { "\($0) %" }].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Palette.muted)
            case .scanning, .connecting:
                Text("Looking for the scale").foregroundStyle(Palette.muted)
            case .idle, .failed:
                Text("No scale: time only").foregroundStyle(Palette.muted)
            }
        }
    }

    // MARK: Armed

    private var armedScreen: some View {
        controls(.disarm, enabled: canStop, idleLabel: "Hold to cancel") {
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                Text("POUR TO START").font(.caption2).tracking(1.3).foregroundStyle(Palette.muted)
                Text("\(brewGrams(Int(((brew.scale.grams ?? 0) * 10).rounded()))) g")
                    .font(.system(size: metricSize * 0.62).monospacedDigit())
                    .foregroundStyle(Palette.text)
                Text("Tared. The clock starts with the first pour.")
                    .font(.caption2).foregroundStyle(Palette.muted)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier("brew-armed")
    }

    // MARK: Running

    private var runningScreen: some View {
        controls(.stop, enabled: canStop, idleLabel: "Hold to stop") {
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                #if os(iOS)
                Text("BREW").font(.caption2).tracking(1.3).foregroundStyle(Palette.muted)
                #endif
                clock
                weightLine
                stepLines
                Spacer(minLength: 0)
                #if os(iOS)
                // The live curve's room, where the done screen's strip will be.
                Color.clear.frame(height: 110)
                #endif
            }
        }
        #if os(iOS)
        .overlay(alignment: .bottom) { liveCurve.padding(.bottom, 64 + 12) }
        #endif
        .accessibilityIdentifier("brew-running")
    }

    /// The time big, as a timer: m:ss. A tap marks the bloom, the first drip…
    private var clock: some View {
        let label = TimelineView(.periodic(from: brew.run?.startedAt ?? .now, by: 1)) { timeline in
            Text(brewTimer(brew.run?.elapsed(at: timeline.date) ?? 0))
                .font(.system(size: metricSize).monospacedDigit())
                .tracking(-metricSize * 0.02)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .foregroundStyle(dimmed ? Palette.muted : Palette.text)
        }
        #if os(iOS)
        return Menu {
            ForEach(BrewMark.Kind.allCases, id: \.self) { kind in
                Button(kind.label) { brew.mark(kind) }
            }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Elapsed time")
        .accessibilityHint("Mark the bloom, first drip, press or drawdown")
        #else
        return label
            .accessibilityLabel("Elapsed time")
        #endif
    }

    /// "123.4 g / 250 g · 1:8.2": the scale now, the water target, the ratio
    /// so far. A scale lost mid-brew says so in amber, its last weight muted,
    /// while it reconnects by itself (the clock keeps going).
    private var weightLine: some View {
        let weight = brew.run?.weightDg
        let target = brew.waterTargetG
        let dose = brew.run.flatMap { _ in brew.setup.doseDg }
        let lost = brew.scaleLost
        return VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(weight.map { "\(brewGrams($0)) g" } ?? (brew.scale.connected || lost ? "0.0 g" : "No scale"))
                    .font(.system(size: metricSize * 0.36).monospacedDigit())
                    .foregroundStyle(dimmed || lost ? Palette.muted : Palette.straw)
                if let target {
                    Text("/ \(brewWater(Int(target * 10))) g")
                        .font(.system(size: metricSize * 0.24).monospacedDigit())
                        .foregroundStyle(Palette.muted)
                }
            }
            if lost {
                Label("Scale lost, reconnecting", systemImage: "exclamationmark.triangle")
                    #if os(iOS)
                    .font(.subheadline.weight(.medium))
                    #else
                    .font(.caption2)
                    #endif
                    .foregroundStyle(Palette.amber)
                    .accessibilityLabel("Scale lost. Reconnecting; the clock keeps going.")
            } else if let weight, let ratio = brewRatio(waterDg: max(weight, 0), doseDg: dose), weight > 0 {
                Text(brewRatioText(ratio)).font(.caption2.monospacedDigit()).foregroundStyle(Palette.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    /// The recipe step due now and the next one with its time.
    @ViewBuilder private var stepLines: some View {
        let cues = brew.cues
        if !cues.isEmpty {
            TimelineView(.periodic(from: brew.run?.startedAt ?? .now, by: 1)) { timeline in
                let elapsed = brew.run?.elapsed(at: timeline.date) ?? 0
                let current = BrewCue.current(cues, elapsed: elapsed)
                let next = (current.map { $0 + 1 } ?? 0)
                VStack(spacing: Self.stepGap) {
                    // The step is the instruction: it wraps (or shrinks) rather than cut off.
                    if let current {
                        let text = brew.cueText(current)
                        Text(text)
                            .font(text.count > Self.longStep ? Self.longStepFont : Self.currentStepFont)
                            .foregroundStyle(dimmed ? Palette.muted : Palette.text)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if cues.indices.contains(next) {
                        Text("\(brewClock(cues[next].atS * 10)) \(brew.cueText(next))")
                            .font(Self.nextStepFont)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                    }
                }
                .padding(.top, Self.stepTop)
            }
        }
    }

    #if os(watchOS)
    private static let currentStepFont = Font.footnote.weight(.medium)
    /// A long step drops a size so it fits in its lines.
    private static let longStepFont = Font.caption2.weight(.medium)
    private static let longStep = 70
    private static let nextStepFont = Font.caption2.monospacedDigit()
    private static let stepGap: CGFloat = 1
    private static let stepTop: CGFloat = 2
    #else
    /// The phone lies on the counter: the steps read from a step away.
    private static let currentStepFont = Font.title2.weight(.semibold)
    private static let longStepFont = Font.title3.weight(.semibold)
    private static let longStep = 90
    private static let nextStepFont = Font.title3.monospacedDigit()
    private static let stepGap: CGFloat = 6
    private static let stepTop: CGFloat = 12
    #endif

    #if os(iOS)
    private var liveCurve: some View {
        let samples = brew.run?.samples ?? []
        let endDs = max(1800, (samples.last?.t ?? 0) + 300)
        return BrewCurveStrip(samples: samples, marks: brew.run?.marks ?? [], endDs: endDs, showsAxis: false,
                              head: true, targetDg: brew.setup.waterDg)
            .frame(width: 272, height: 70)
            .opacity(samples.isEmpty ? 0 : 1)
            .allowsHitTesting(false)
    }
    #endif

    // MARK: Done

    private var doneScreen: some View {
        BrewFinished(brew: brew, metricSize: metricSize, shownAt: doneShownAt ?? .now, dimmed: dimmed)
            .accessibilityIdentifier("brew-done")
    }

    // MARK: Hold

    private func controls<Content: View>(_ command: Command, enabled: Bool, idleLabel: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        let layout = content()
        let stopping = command != .start
        let title = command == .start ? holdLabel : command == .stop ? "Hold to stop" : "Hold to cancel"
        #if os(watchOS)
        // As Pull's target: a tap on the bag shows the dose, on the dose the setup.
        let bag = readyArtwork(for: bean)
        let tap: (() -> Void)? = if command == .start && visit.active && !dimmed {
            if let bag {
                { if readyArtwork(for: bean)?.visit == bag.visit { tapDose() } }
            } else {
                { if readyArtwork(for: bean) == nil { tapDose() } }
            }
        } else { nil }
        let swipe: ((CGSize) -> Void)? = command == .start && beans.count > 1 && !editingSetup
            ? { select(index + ($0.width < 0 ? 1 : -1)) } : nil
        return HoldSurface(
            stopping: stopping, fullScreen: true, enabled: enabled, action: { perform(command) },
            tapExcludedArea: tap, selectBySwipe: swipe,
            swipeChanged: swipe == nil ? nil : { draggingBeans = $0 },
            tappedArea: tap == nil ? .null : doseTapArea, selectionID: bean?.id,
            completionHaptic: command != .stop,
            otherTapArea: command == .start ? actionRowArea : .null,
            otherTap: command == .start ? { tapActionRow() } : nil
        ) { holding in
            VStack(spacing: 0) {
                layout
                ZStack {
                    Color.clear
                    if enabled {
                        Button {
                            // The double tap does what the hold does: with the
                            // kettle off it heats (`primary`), else it brews.
                            // The stop plays the melodic done itself (BrewController.stop).
                            if command != .stop { WKInterfaceDevice.current().play(stopping ? .stop : .start) }
                            perform(command)
                        } label: {
                            Text(holding ? title : idleLabel).font(.footnote.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .handGestureShortcut(.primaryAction)
                        .accessibilityLabel(command == .start ? holdAccessibility : title)
                    } else if command == .start {
                        readyContext.font(.caption2)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(height: 20)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { actionRowArea = $0 }
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityActions {
            // With the kettle off this is "Heat to 93°", asked first, as Pull's wake.
            if enabled { Button(command == .start ? holdAccessibility : title) { confirming = command } }
            if command == .start, !canHeat, let action = kettleAction {
                Button(action.title) { confirmingKettle = true }
            }
        }
        #else
        return VStack(spacing: 0) {
            layout
            if enabled {
                HoldSurface(stopping: stopping, fullScreen: false, enabled: true, action: { perform(command) }) { holding in
                    Label {
                        Text(holding ? title : idleLabel)
                    } icon: {
                        if command == .start && canHeat {
                            Image("PullKettle").resizable().scaledToFit().frame(height: 17)
                        } else if command == .start { BrewGlyph(outline: Palette.text, drop: Palette.straw, height: 17) }
                        else { Image(systemName: command == .stop ? "stop" : "xmark") }
                    }
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 248, height: PhoneReadyLayout.pillHeight)
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(command == .start ? holdAccessibility : title)
                .accessibilityAction { confirming = command }
                if command == .start {
                    readyContext.font(.caption2).lineLimit(1).frame(height: PhoneReadyLayout.contextHeight)
                        .padding(.top, PhoneReadyLayout.contextTop)
                }
            } else if command == .start {
                ZStack {
                    Color.clear
                    if kettleHeats && credential != nil && brew.message == nil, !heatWaiting {
                        // As Pull's slot while the Micra heats; a tap offers Switch off.
                        Button { confirmingKettle = true } label: {
                            kettleHeatingLabel.font(.footnote)
                                .frame(width: 248, height: PhoneReadyLayout.pillHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(kettleAction == nil || !visit.active)
                        .accessibilityLabel(kettleAccessibility)
                        .accessibilityHint(kettleAction?.title ?? "")
                    } else {
                        // Includes "Heating" right after the hold's Heat.
                        readyContext.font(.footnote)
                    }
                }
                .frame(height: PhoneReadyLayout.pillHeight + PhoneReadyLayout.contextTop + PhoneReadyLayout.contextHeight)
            } else {
                Color.clear.frame(height: 52).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        #endif
    }
}

/// The done screen for a brew (design/components.md "Brew done"), paced
/// like a finished shot: the time big (m:ss, truncated like the scale),
/// "250 g water · 15.0 g in · 1:16.7" with the bean on its own line, the
/// saved row, the curve replaying from the left, and the countdown dripper
/// back to ready after the shot's timeout (`Done.end`). Any touch stops the
/// countdown and shows Done. A brew the scale saw no pour for asks first.
struct BrewFinished: View {
    let brew: BrewController
    let metricSize: CGFloat
    let shownAt: Date
    var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A touch on the screen: the result waits for Done.
    @State private var interacted = false
    @State private var settled = false
    /// The difference to the last brew like this one, when it was known
    /// before the morph (as for a shot: one arriving later is not slid in).
    @State private var difference: Int?

    private var countsDown: Bool {
        !interacted && !brew.finishedUnpoured && !brew.storageFailed && brew.saveStatus != .queued(retryNeeded: true)
    }

    private struct Countdown: Equatable {
        let shownAt: Date
        let counts: Bool
    }

    var body: some View {
        Group {
            if dimmed {
                // As a finished shot: the dimmed screen redraws once more when
                // the time turns into the difference (a cut, as it can't fade).
                TimelineView(.explicit([shownAt, shownAt.addingTimeInterval(Done.morphAt)])) { timeline in
                    content(Done.end + 1, clock: settled ? Done.end + 1 : timeline.date.timeIntervalSince(shownAt))
                }
            } else {
                TimelineView(.animation(minimumInterval: nil, paused: settled)) { timeline in
                    let t = settled ? Done.end + 1 : timeline.date.timeIntervalSince(shownAt)
                    content(t, clock: t)
                }
            }
        }
        .onAppear(perform: takePrevious)
        .onChange(of: brew.finishedPreviousDs) { _, _ in takePrevious() }
        .onChange(of: brew.finished?.durationDs) { _, _ in takePrevious() }
        .simultaneousGesture(TapGesture().onEnded { interacted = true })
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in interacted = true })
        .task(id: shownAt) {
            settled = false
            let left = Done.end + 0.3 - Date.now.timeIntervalSince(shownAt)
            if left > 0 { do { try await Task.sleep(for: .seconds(left)) } catch { return } }
            settled = true
        }
        // Back to ready when the dripper has drained, as a shot goes back to Pull.
        .task(id: Countdown(shownAt: shownAt, counts: countsDown)) {
            guard countsDown else { return }
            let left = Done.end - Date.now.timeIntervalSince(shownAt)
            if left > 0 { do { try await Task.sleep(for: .seconds(left)) } catch { return } }
            if countsDown { brew.acknowledge() }
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: saved)
        #endif
    }

    private var saved: Bool {
        if case .saved = brew.saveStatus { return true }
        return false
    }

    /// The time turns into the difference late in the countdown (a shot's
    /// `takePrevious`): only when it is known before the morph.
    private func takePrevious() {
        guard difference == nil, Date.now.timeIntervalSince(shownAt) < Done.morphAt,
              let found = brewTimeDifference(brew.finished?.durationDs, previous: brew.finishedPreviousDs) else { return }
        difference = found
    }

    /// `t` drives the draw-in; `clock` is the time since the screen appeared,
    /// which the time turns into the difference on (dimmed: the last redraw's).
    private func content(_ t: Double, clock: Double) -> some View {
        let finished = brew.finished
        let samples = finished?.samples ?? []
        let duration = finished?.durationDs ?? 0
        let facts = BrewFacts(samples: samples, stopDs: duration)
        let morph = difference.map { _ in Done.morph(dimmed ? (clock < Done.morphAt ? 0 : Done.end + 1) : clock) }
        return GeometryReader { geo in ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: Self.top)
                Group {
                    if let difference, let morph, morph.swapped {
                        let text = brewDifferenceText(difference)
                        Group {
                            if text.unit.isEmpty {
                                Text(text.value)
                                    .font(.system(size: metricSize).monospacedDigit())
                                    .tracking(-metricSize * 0.02)
                            } else {
                                PullMetric(value: text.value, unit: text.unit, size: metricSize)
                            }
                        }
                        .foregroundStyle(Palette.muted)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(brewDifferenceSpoken(difference))
                    } else {
                        Text(brewClock(duration))
                            .font(.system(size: metricSize).monospacedDigit())
                            .tracking(-metricSize * 0.02)
                            .accessibilityLabel("Brew time \(brewClock(duration))")
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .opacity(morph?.opacity ?? 1)
                .offset(y: reduceMotion ? 0 : morph?.offset ?? 0)
                VStack(spacing: 1) {
                    if !summary.isEmpty {
                        Text(summary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    if let bean = brew.finishedBeanName, !bean.isEmpty {
                        Text(bean).lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.8)
                    }
                }
                .font(.system(size: Done.detailsSize))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 8)
                .padding(.top, Done.detailsGap)
                .rise(t, at: 0.3, reduceMotion: reduceMotion)
                savedRow(t)
                    .frame(height: Done.savedLine)
                    .padding(.top, Done.savedGap)
                    .rise(t, at: 0.5, reduceMotion: reduceMotion)
                if let sub = status.sub {
                    Text(sub).font(.system(size: Done.subSize)).foregroundStyle(Palette.dim)
                        .lineLimit(2).minimumScaleFactor(0.8).padding(.top, 2).padding(.horizontal, 8)
                }
                if samples.count > 1, !brew.finishedUnpoured {
                    BrewCurveStrip(samples: samples, pours: facts.pours, marks: finished?.marks ?? [], endDs: duration,
                                   reveal: reduceMotion ? 1 : Done.linear(t, from: 0.5, over: 2.4),
                                   weightStroke: Done.weightStroke, showsAxis: Self.axis, flowStroke: Done.flowStroke)
                        .frame(width: Done.strip.width, height: Done.strip.height + (Self.axis ? 17 : 0))
                        .padding(.top, Self.stripGap)
                        .environment(\.pullAccent, dimmed ? Palette.muted : Palette.straw)
                }
                Spacer(minLength: 8)
                actions(t)
                    .padding(.bottom, Self.bottom)
            }
            .frame(maxWidth: .infinity, minHeight: geo.size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        #if os(watchOS)
        // The whole screen, as for a finished shot; the top inset clears the clock.
        .ignoresSafeArea()
        #endif
    }

    #if os(watchOS)
    // The watch fits it on one screen: no time axis (the time is above), tighter gaps.
    private static let top: CGFloat = 34
    private static let bottom: CGFloat = 2
    private static let axis = false
    private static let stripGap: CGFloat = 6
    #else
    private static let top: CGFloat = 24
    private static let bottom: CGFloat = 12
    private static let axis = true
    private static let stripGap = Done.stripGap
    #endif

    /// "250 g water · 15.0 g in · 1:16.7"; the bean goes on the next line.
    private var summary: String {
        guard let brew = brew.finished else { return "" }
        var parts: [String] = []
        if let water = brew.waterDg { parts.append("\(brewWater(water)) g water") }
        if let dose = brew.doseDg { parts.append("\(brewGrams(dose)) g in") }
        if let ratio = brewRatio(waterDg: brew.waterDg, doseDg: brew.doseDg) { parts.append(brewRatioText(ratio)) }
        return parts.joined(separator: " · ")
    }

    private var status: PullDoneStatus {
        #if os(watchOS)
        let device = "this watch"
        #else
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "this iPad" : "this phone"
        #endif
        if brew.finishedUnpoured {
            #if os(watchOS)
            return PullDoneStatus(text: "No pour on the scale")
            #else
            return PullDoneStatus(text: "No pour on the scale", sub: "Save it anyway, or discard it")
            #endif
        }
        let restarted = brew.finishedScaleRestarted ? "The scale restarted; its weight was carried over" : nil
        if brew.storageFailed { return PullDoneStatus(text: "Couldn’t save the brew on \(device)") }
        switch brew.saveStatus {
        case .queued(retryNeeded: true):
            return PullDoneStatus(check: .local, text: "Saved on \(device)", sub: restarted ?? "Syncs when the server is back")
        case .queued(retryNeeded: false), nil:
            return PullDoneStatus(check: .local, text: "Saving", sub: restarted)
        case .saved(let withoutCurve):
            return PullDoneStatus(check: .server, text: "Saved",
                                  sub: withoutCurve ? "Pull Web did not take the curve" : restarted)
        }
    }

    private func savedRow(_ t: Double) -> some View {
        let status = status
        return HStack(spacing: Done.checkGap) {
            if let check = status.check {
                PullCheckMark()
                    .trim(from: 0, to: reduceMotion ? 1 : Done.ease.at(t, from: 0.7, over: 0.5))
                    .stroke(check == .server ? Palette.green : Palette.muted,
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: Done.check, height: Done.check)
                    .accessibilityHidden(true)
            }
            Text(status.text)
                .font(.system(size: Done.savedSize))
                .foregroundStyle(status.check == .server ? Palette.green
                                 : brew.finishedUnpoured ? Palette.amber : Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4), value: status)
    }

    @ViewBuilder private func actions(_ t: Double) -> some View {
        if brew.finishedUnpoured {
            HStack(spacing: 8) {
                Button("Discard", role: .destructive, action: brew.discardUnpoured).pullGlassButton()
                Button("Save", action: brew.keepUnpoured).pullGlassButton()
            }
            .disabled(dimmed)
        } else if brew.storageFailed {
            VStack(spacing: 6) {
                Button("Retry saving", action: brew.save).pullGlassButton()
                doneButton
            }
        } else if countsDown {
            Button(action: brew.acknowledge) {
                BrewCountdownGlyph(drained: Done.easeIn.at(t, from: 1.2, over: 1.2),
                                   unwound: Done.linear(t, from: 2.4, over: Done.outlineEnd - 2.4))
                    .frame(width: Done.drop.width * 1.15, height: Done.drop.height)
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Brew")
            .rise(t, at: 1.1, reduceMotion: reduceMotion)
            .opacity(dimmed ? 0 : 1)
            .disabled(dimmed)
        } else {
            doneButton
        }
    }

    private var doneButton: some View {
        Button("Done", action: brew.acknowledge)
            .pullGlassButton()
            .disabled(dimmed)
            #if os(iOS)
            .keyboardShortcut(.defaultAction)
            #endif
    }
}

/// The brew done screen's countdown: the dripper's outline unwinds and its
/// drop drains first, as the countdown drop does for a shot.
struct BrewCountdownGlyph: View {
    /// 0...1 drained.
    let drained: Double
    /// 0...1 unwound.
    let unwound: Double

    var body: some View {
        GeometryReader { geo in
            let box = BrewDripper.viewBox
            let scale = min(geo.size.width / box.width, geo.size.height / box.height)
            let transform = CGAffineTransform(scaleX: scale, y: scale)
            let stroke = StrokeStyle(lineWidth: 5 * scale, lineCap: .round, lineJoin: .round)
            ZStack {
                Path(BrewDripper.outline).applying(transform).stroke(Palette.track, style: stroke)
                Path(BrewDripper.outline).applying(transform).trim(from: 0, to: 1 - unwound)
                    .stroke(Palette.muted, style: stroke)
                    .opacity(unwound < 1 ? 1 : 0)
                Path(BrewDripper.drop).applying(transform).fill(Palette.straw)
                    .opacity(1 - drained)
            }
            .frame(width: box.width * scale, height: box.height * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

#if os(iOS)
/// The next brew's numbers: a tap on the grams on the ready screen. Coffee,
/// water and temperature take the keyboard (decimal pad) or the steppers.
struct BrewSetupSheet: View {
    let brew: BrewController
    var credential: PullWebCredential? = nil
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Field?
    /// The rows' width and what each number row needs on one line.
    @State private var rowWidth: CGFloat = 0
    @State private var needed: [Field: CGFloat] = [:]

    private enum Field { case dose, water, temperature, grind }

    /// All number rows switch together, so they stay alike.
    private var stacked: Bool { rowWidth > 0 && (needed.values.max() ?? 0) > rowWidth }

    var body: some View {
        NavigationStack {
            PullForm {
                Section {
                    numberRow("Coffee", value: dose, range: 3...100, step: 0.1, digits: 1, unit: "g", field: .dose)
                    numberRow("Water", value: water, range: 20...2000, step: 1, digits: 0...1, unit: "g", field: .water)
                    LabeledContent("Ratio") {
                        Text(brew.setup.ratio.map(brewRatioText) ?? "—").monospacedDigit()
                    }
                } footer: {
                    Text("The water is the target; the scale measures what you pour.")
                }
                Section {
                    LabeledContent("Grind") {
                        TextField("Grind", text: Binding(get: { brew.setup.grind ?? "" }, set: { brew.setup.grind = $0 }),
                                  prompt: Text("Optional"))
                            .multilineTextAlignment(.trailing)
                            .focused($typing, equals: .grind)
                    }
                    // No kettles on the server: no row.
                    if !brew.kettles.isEmpty {
                        Picker("Kettle", selection: kettle) {
                            Text("No kettle").tag(nil as String?)
                            ForEach(brew.kettleChoices) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.menu)
                    }
                    numberRow("Temperature", value: temperature, range: BrewWater.range, step: 0.5, digits: 0...1,
                              unit: "°C", field: .temperature)
                } footer: {
                    if let kettle = brew.smartKettle {
                        Text("The \(kettle.name) takes this temperature as its target. It heats only when you tap Heat.")
                    }
                }
                Section {
                    // The same setting as the "First pour" chip on the ready screen.
                    Toggle("Start on first pour", isOn: Binding(get: { brew.startOnPour }, set: { brew.startOnPour = $0 }))
                } footer: {
                    Text("Hold to arm: the scale tares, and the clock starts when the weight rises past 2\u{00A0}g.")
                }
            }
            .navigationTitle("Next brew")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        typing = nil
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.selection, trigger: brew.setup.doseDg)
        // A temperature changed here goes to the smart kettle, a moment after the last step.
        .onChange(of: brew.setup.waterTempC) { _, _ in
            if let credential { brew.sendKettleTarget(credential) }
        }
    }

    /// The chosen kettle, while it is on the server ("No kettle" otherwise).
    private var kettle: Binding<String?> {
        Binding(get: { brew.chosenKettle?.id },
                set: { id in brew.pickKettle(brew.kettles.first { $0.id == id }, credential: credential) })
    }

    /// A number typed on the decimal pad (taken when the field loses focus)
    /// with a stepper beside it for small changes. The label never wraps or
    /// truncates: each row is one line (label, value and unit, stepper) when
    /// every number row fits on one line at its widest value; otherwise every one of them puts
    /// the label above the value and its stepper (a narrow sheet, larger
    /// text), so the rows stay alike.
    private func numberRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                           digits: ClosedRange<Int>, unit: String, field: Field) -> some View {
        let clamped = Binding<Double>(get: { value.wrappedValue },
                                      set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) })
        let entry = HStack(spacing: 4) {
            // No placeholder: a fixed-size field is as wide as its
            // placeholder, which pushed long labels off the row.
            TextField("", value: clamped, format: .number.precision(.fractionLength(digits)).grouping(.never))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($typing, equals: field)
                .fixedSize()
                .frame(minWidth: 28, alignment: .trailing)
                .accessibilityLabel("\(title) in \(unit == "g" ? "grams" : "degrees")")
            Text(unit).foregroundStyle(Palette.muted).accessibilityHidden(true)
        }
        let stepper = Stepper(title, value: clamped, in: range, step: step).labelsHidden().fixedSize()
        // The widest number the row can show (its upper bound with every
        // fraction digit), so stepping never flips the layout.
        let widest = range.upperBound.formatted(.number.precision(.fractionLength(digits.upperBound)).grouping(.never))
        return Group {
            if stacked {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                    HStack(spacing: 8) {
                        entry
                        Spacer(minLength: 8)
                        stepper
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(title).lineLimit(1)
                    Spacer(minLength: 4)
                    entry
                    stepper
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { rowWidth = $0 }
        .background {
            // What this row needs on one line at its widest number, measured
            // in the current text size.
            HStack(spacing: 8) {
                Text(title)
                Color.clear.frame(width: 4)
                HStack(spacing: 4) {
                    Text(widest).monospacedDigit()
                    Text(unit)
                }
                Stepper(title, value: .constant(0), in: 0...1).labelsHidden()
            }
            .fixedSize()
            .hidden()
            .accessibilityHidden(true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { needed[field] = $0 }
        }
    }

    private func numberRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                           digits: Int, unit: String, field: Field) -> some View {
        numberRow(title, value: value, range: range, step: step, digits: digits...digits, unit: unit, field: field)
    }

    private var dose: Binding<Double> {
        Binding(get: { Double(brew.setup.doseDg ?? 150) / 10 },
                set: { brew.setup.doseDg = Int(($0 * 10).rounded()) })
    }

    private var water: Binding<Double> {
        Binding(get: { Double(brew.setup.waterDg ?? 2500) / 10 },
                set: { brew.setup.waterDg = Int(($0 * 10).rounded()) })
    }

    private var temperature: Binding<Double> {
        Binding(get: { brew.setup.waterTempC ?? 94 }, set: { brew.setup.waterTempC = $0 })
    }
}
#endif

#if os(watchOS)
/// The watch's Next brew menu, from a tap on the grams: dose, water and
/// temperature on the Crown, the brewer and the recipe (switching is
/// common), the kettle, and Start on first pour (per device).
struct BrewWatchSetupSheet: View {
    let brew: BrewController
    let credential: PullWebCredential?
    let beanID: String?

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    BrewCrownValue(title: "Coffee", unit: "g", range: 30...1000, step: 1, text: brewGrams,
                                   color: Palette.straw, value: Binding(get: { brew.setup.doseDg ?? 150 }, set: { brew.setup.doseDg = $0 }))
                } label: {
                    row("Coffee", brew.setup.doseDg.map { "\(brewGrams($0)) g" } ?? "—")
                }
                NavigationLink {
                    BrewCrownValue(title: "Water", unit: "g", range: 200...20000, step: 10, text: brewWater,
                                   color: Palette.text, value: Binding(get: { brew.setup.waterDg ?? 2500 }, set: { brew.setup.waterDg = $0 }))
                } label: {
                    row("Water", brew.setup.waterDg.map { "\(brewWater($0)) g" + (brew.setup.ratio.map { " · " + brewRatioText($0) } ?? "") } ?? "—")
                }
                NavigationLink {
                    temperaturePage
                } label: {
                    row("Temperature", brew.setup.waterTempC.map { "\(Self.halfDegrees(Int(($0 * 2).rounded()))) °C" } ?? "—")
                }
                NavigationLink {
                    BrewChoiceList(title: "Brewer", options: brewers, selected: brew.setup.brewerID, none: nil) { id in
                        if let brewer = brew.brewers.first(where: { $0.id == id }) {
                            brew.pinBrewer(brewer, credential: credential, beanID: beanID)
                        }
                    }
                } label: {
                    row("Brewer", brew.brewer?.name ?? BrewMethod.label(brew.setup.method) ?? "None")
                }
                NavigationLink {
                    BrewChoiceList(title: "Recipe", options: recipes, selected: brew.setup.recipeID, none: "No recipe") { id in
                        brew.pickRecipe(brew.recipes.first { $0.id == id }, credential: credential)
                    }
                } label: {
                    row("Recipe", brew.recipe?.name ?? (brew.setup.recipeText?.isEmpty == false ? "Recipe" : "No recipe"))
                }
                // No kettles on the server: no row.
                if !brew.kettles.isEmpty {
                    NavigationLink {
                        BrewWatchKettlePage(brew: brew, credential: credential, options: kettles)
                    } label: {
                        row("Kettle", brew.chosenKettle?.name ?? "No kettle")
                    }
                }
                Toggle(isOn: Binding(get: { brew.startOnPour }, set: { brew.startOnPour = $0 })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Start on first pour")
                        Text("The clock starts with the pour").font(.caption2).foregroundStyle(Palette.muted)
                    }
                }
                .tint(Palette.straw)
            }
            .navigationTitle("Next brew")
        }
    }

    /// The temperature in half degrees, as the Crown steps it (0.5 °C a
    /// detent). Unset, the page starts at 93 °C and sets nothing until the
    /// value moves; a change goes to a smart kettle as its target once the
    /// Crown settles (the phone's Temperature row does the same).
    private var temperature: Binding<Int> {
        let shown = Int(((brew.setup.waterTempC ?? 93) * 2).rounded())
        return Binding(get: { shown }, set: { halves in
            guard halves != shown else { return }
            brew.setup.waterTempC = Double(halves) / 2
            if let credential { brew.sendKettleTarget(credential) }
        })
    }

    private var temperaturePage: some View {
        BrewCrownValue(title: "Temperature", unit: "°C",
                       range: Int(BrewWater.range.lowerBound * 2)...Int(BrewWater.range.upperBound * 2),
                       step: 1, text: Self.halfDegrees, color: Palette.text, value: temperature)
    }

    #if DEBUG
    /// Screenshots (`BrewScreenSnapshot`): the Temperature page as opened.
    var debugTemperaturePage: some View { NavigationStack { temperaturePage } }
    #endif

    /// "93", "92,5": the half only when there is one, in the locale's separator.
    static func halfDegrees(_ halves: Int) -> String {
        (Double(halves) / 2).formatted(.number.precision(.fractionLength(0...1)))
    }

    private var brewers: [(id: String, name: String)] {
        brew.brewerChoices.map { ($0.id, $0.name) }
    }

    private var recipes: [(id: String, name: String)] {
        brew.recipeChoices.map { ($0.id, $0.name) }
    }

    private var kettles: [(id: String, name: String)] {
        brew.kettleChoices.map { ($0.id, $0.name) }
    }

    private func row(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(Palette.muted)
            Text(value).lineLimit(2).minimumScaleFactor(0.8)
        }
    }
}

/// One number on the Crown, big: the coffee in Straw, the water in the
/// text colour. A finger dragged up or down on the number moves it too, in
/// the Crown's steps and limits, a click for each step.
private struct BrewCrownValue: View {
    let title: String
    let unit: String
    let range: ClosedRange<Int>
    let step: Int
    let text: (Int) -> String
    let color: Color
    @Binding var value: Int
    /// The value when the finger went down.
    @State private var dragStart: Int?

    /// How far the finger moves for one step.
    static let dragStep: CGFloat = 8

    var body: some View {
        VStack(spacing: 4) {
            PullMetric(value: text(value), unit: unit, size: 44)
                .foregroundStyle(color)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(drag)
            Text("Turn the Crown or drag").font(.caption2).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focusEffectDisabled()
        .digitalCrownRotation(detent: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: { value = $0 }),
                              from: range.lowerBound, through: range.upperBound, by: step,
                              isContinuous: false, isHapticFeedbackEnabled: true)
        .navigationTitle(title)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue("\(text(value)) \(unit == "g" ? "grams" : unit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }

    /// Up raises the value: one step per `dragStep` points, from where the
    /// finger went down, within the range.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drag in
                let start = dragStart ?? min(max(value, range.lowerBound), range.upperBound)
                if dragStart == nil { dragStart = start }
                let steps = Int((-drag.translation.height / Self.dragStep).rounded(.towardZero))
                let next = BrewCrownValue.dragged(start, steps: steps, step: step, range: range)
                if next != value {
                    value = next
                    WKInterfaceDevice.current().play(.click)
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    static func dragged(_ start: Int, steps: Int, step: Int, range: ClosedRange<Int>) -> Int {
        min(max(start + steps * step, range.lowerBound), range.upperBound)
    }
}

/// The Kettle row's page: which kettle, and for a smart one its status
/// with Heat or Switch off (asked first), so a ready kettle can be
/// switched off too.
private struct BrewWatchKettlePage: View {
    let brew: BrewController
    let credential: PullWebCredential?
    let options: [(id: String, name: String)]
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let kettle = brew.smartKettle {
                let status = brew.kettle.status(for: kettle.id)
                Section {
                    HStack(spacing: 6) {
                        if brew.kettle.switching {
                            ProgressView().controlSize(.mini).frame(width: 8, height: 8)
                        } else {
                            Circle().fill(KettleText.dot(status).color).frame(width: 7, height: 7)
                        }
                        Text(statusText(status)).monospacedDigit().lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                    if let action = brew.kettleAction {
                        Button(action.title) { confirming = true }
                    }
                } header: {
                    Text(kettle.name)
                }
            }
            Section {
                choice("No kettle", id: nil)
                ForEach(options, id: \.id) { choice($0.name, id: $0.id) }
            }
        }
        .navigationTitle("Kettle")
        .confirmationDialog(brew.kettleAction?.title ?? "", isPresented: $confirming, titleVisibility: .hidden) {
            if let action = brew.kettleAction {
                Button(action.title) {
                    WKInterfaceDevice.current().play(.click)
                    brew.powerKettle(on: action.on, credential: credential)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func statusText(_ status: WebKettleStatus?) -> String {
        guard let status else { return "No reading yet" }
        if KettleText.heats(status) { return KettleText.heating(status) }
        // The Heat button sits right below: the state alone.
        if status.state == "off" { return "Kettle off" }
        return KettleText.context(status) ?? status.label
    }

    private func choice(_ name: String, id: String?) -> some View {
        Button {
            brew.pickKettle(brew.kettles.first { $0.id == id }, credential: credential)
            dismiss()
        } label: {
            HStack {
                Text(name).lineLimit(2)
                Spacer(minLength: 4)
                if id == brew.chosenKettle?.id { Image(systemName: "checkmark").foregroundStyle(Palette.straw) }
            }
        }
    }
}

/// Pick one (or none): a tap picks and goes back.
private struct BrewChoiceList: View {
    let title: String
    let options: [(id: String, name: String)]
    let selected: String?
    /// "No recipe": a row that clears the choice; nil when it can't be cleared.
    let none: String?
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let none {
                choice(none, id: nil)
            }
            ForEach(options, id: \.id) { option in
                choice(option.name, id: option.id)
            }
            if options.isEmpty {
                Text("Add \(title.lowercased())s in Pull Web").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .navigationTitle(title)
    }

    private func choice(_ name: String, id: String?) -> some View {
        Button {
            pick(id)
            dismiss()
        } label: {
            HStack {
                Text(name).lineLimit(2)
                Spacer(minLength: 4)
                if id == selected { Image(systemName: "checkmark").foregroundStyle(Palette.straw) }
            }
        }
    }
}
#endif

#if os(watchOS)
/// A brew running on the iPhone, mirrored: the time (counted here from its
/// start), the weight in Straw against the target, the step due now and the
/// next. Read only: the phone holds the scale and stops the brew. Step
/// changes buzz here too.
struct BrewMirrorScreen: View {
    let mirror: BrewMirror
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 3) {
            Spacer(minLength: 0)
            Text("ON IPHONE").font(.caption2).tracking(1.3).foregroundStyle(Palette.muted)
            TimelineView(.periodic(from: mirror.startedAt, by: 1)) { timeline in
                Text(brewTimer(timeline.date.timeIntervalSince(mirror.startedAt)))
                    .font(.system(size: 46).monospacedDigit())
                    .tracking(-0.9)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .foregroundStyle(dimmed ? Palette.muted : Palette.text)
                    .accessibilityLabel("Elapsed time")
            }
            weight
            if mirror.scaleLost {
                Label("Scale lost, reconnecting", systemImage: "exclamationmark.triangle")
                    .font(.caption2).foregroundStyle(Palette.amber)
            }
            if let step = mirror.step {
                Text(step)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(dimmed ? Palette.muted : Palette.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            if let next = mirror.next {
                Text(next).font(.caption2.monospacedDigit()).foregroundStyle(Palette.muted)
                    .lineLimit(2).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onChange(of: mirror.step) { _, step in
            if step != nil, scenePhase == .active { WKInterfaceDevice.current().play(.notification) }
        }
        .accessibilityIdentifier("brew-mirror")
    }

    @ViewBuilder private var weight: some View {
        if mirror.scale {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(mirror.weightDg.map { "\(brewGrams($0)) g" } ?? "0.0 g")
                    .font(.system(size: 17).monospacedDigit())
                    .foregroundStyle(dimmed || mirror.scaleLost || !mirror.weightFresh() ? Palette.muted : Palette.straw)
                if let target = mirror.targetDg {
                    Text("/ \(brewWater(target)) g").font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } else {
            Text("No scale: time only").font(.caption2).foregroundStyle(Palette.muted)
        }
    }
}
#endif

extension KettleText.Dot {
    /// Ready green, heating amber, else grey (Pull Web's kettle dot).
    var color: Color {
        switch self {
        case .green: Palette.dotGreen
        case .amber: Palette.amber
        case .grey: Palette.muted.opacity(0.6)
        }
    }
}
