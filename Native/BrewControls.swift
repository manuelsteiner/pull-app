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
    @State private var editingDose = false
    @State private var doseTapArea: CGRect = .null
    @State private var choosingMark = false
    #else
    private let dimmed = false
    private let metricSize: CGFloat = 86
    @State private var editingSetup = false
    #endif
    @State private var doneShownAt: Date?
    @State private var confirming: Command?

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
            storedSelectionTimes = timeData
            storedSelections = data
        }
    }

    private var context: BrewController.ReadyContext? {
        credential.map { .init(credential: $0, beanID: bean?.id, beanName: bean?.name) }
    }

    private var canStart: Bool { visit.active && !dimmed && credential != nil && brew.screen == .ready }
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
            #if os(watchOS)
            .toolbarVisibility(openSettings != nil && brew.screen == .ready ? .visible : .hidden, for: .navigationBar)
            #endif
            .task(id: visit) { await brew.maintainScale(active: visit.active) }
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
            .task(id: DefaultsRequest(device: credential, beanID: bean?.id, active: visit.active,
                                      stale: brew.defaultsFor == nil)) {
                guard visit.active, let credential else { return }
                await brew.loadDefaults(credential, beanID: bean?.id)
            }
            .onChange(of: context?.beanID, initial: true) { _, _ in brew.readyContext = canStart ? context : nil }
            .onChange(of: canStart) { _, _ in brew.readyContext = canStart ? context : nil }
            .onChange(of: brew.screen) { previous, screen in
                if screen == .done { doneShownAt = .now }
                if screen == .ready { doneShownAt = nil }
                #if os(watchOS)
                if screen != .ready { editingDose = false }
                #endif
                if previous == .armed, screen == .ready, brew.message != nil { BrewHaptics.play(.warning) }
            }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
                Button(confirmTitle) { if let confirming { perform(confirming) } }
                Button("Cancel", role: .cancel) {}
            }
            #if os(iOS)
            .sheet(isPresented: $editingSetup) {
                BrewSetupSheet(brew: brew)
            }
            #endif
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
        case .start: brew.startOnPour && brew.scale.connected ? "Start on first pour?" : "Start brew?"
        case .stop: "Stop brew?"
        case .disarm: "Cancel brew?"
        case nil: ""
        }
    }

    private func perform(_ command: Command) {
        switch command {
        case .start:
            guard canStart, let context else { return }
            brew.hold(context)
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
        brew.startOnPour && brew.scale.connected ? "Hold to arm" : "Hold to brew"
    }

    private var readyScreen: some View {
        controls(.start, enabled: canStart, idleLabel: holdLabel) {
            VStack(spacing: 3) {
                #if os(iOS)
                statusRow.frame(height: 32)
                #else
                if openSettings != nil {
                    WatchReadyHeader { EmptyView() } status: { statusRow }
                }
                #endif
                Spacer(minLength: 0)
                carousel
                #if os(iOS)
                chips.padding(.top, 10)
                #endif
                Spacer(minLength: 0)
            }
        }
        #if os(watchOS)
        .offset(y: openSettings == nil ? 0 : -WatchReadyLayout.toolbarDrop)
        .toolbar {
            if let openSettings {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape", action: openSettings)
                }
            }
        }
        #endif
        .accessibilityIdentifier("brew-ready")
    }

    @ViewBuilder private var carousel: some View {
        #if os(watchOS)
        let content = WatchReadyCarousel {
            card(bean)
        } dots: {
            if beans.count > 1 && !editingDose { dots }
        }
        if editingDose {
            content.focusable()
                .focusEffectDisabled()
                .digitalCrownRotation(detent: Binding(get: { brew.setup.doseDg ?? 150 }, set: { brew.setup.doseDg = $0 }),
                                      from: 30, through: 1000, by: 1,
                                      isContinuous: false, isHapticFeedbackEnabled: true)
        } else if beans.count > 1 && visit.active && !dimmed {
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

    private func card(_ shown: WebBean?) -> some View {
        let setup = brew.setup
        let dose = setup.doseDg.map(brewGrams) ?? "—"
        return VStack(spacing: 3) {
            #if os(watchOS)
            PullReadyBeanTitle(name: shown?.name ?? "Brew", origin: shown?.origin,
                               nameFont: .headline.weight(.medium), descriptionFont: .caption2, muted: Palette.muted)
            #else
            PullReadyBeanTitle(name: shown?.name ?? "Brew", origin: shown?.origin,
                               nameFont: .headline.weight(.medium), descriptionFont: .subheadline, muted: Palette.muted)
            #endif
            Button(action: editDose) {
                PullReadyTargetSlot(showsBag: false) { EmptyView() } grams: {
                    PullMetric(value: dose, unit: "g", size: metricSize + 4)
                        #if os(watchOS)
                        .foregroundStyle(editingDose ? Palette.straw : Palette.text)
                        #endif
                }
            }
            .buttonStyle(.plain)
            #if os(watchOS)
            .frame(width: 132)
            .padding(.top, 5)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { doseTapArea = $0 }
            #else
            .frame(maxWidth: 240)
            #endif
            .disabled(!visit.active || dimmed || shown?.id != bean?.id)
            .accessibilityLabel("Dose \(dose) grams")
            .accessibilityHint("Change the dose")
            Text(waterLine(setup))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            #if os(iOS)
            if let line = setupLine(setup) {
                Text(line).font(.caption2.monospacedDigit()).foregroundStyle(Palette.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            #else
            if editingDose {
                Text("Turn the Crown").font(.caption2).foregroundStyle(Palette.straw)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
    }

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
        editingDose.toggle()
        WKInterfaceDevice.current().play(.click)
        #else
        editingSetup = true
        #endif
    }

    #if os(iOS)
    /// The brewer and the recipe: a tap switches them.
    private var chips: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(brew.brewers.filter { $0.archivedAt == nil || $0.id == brew.setup.brewerID }) { brewer in
                    Button {
                        brew.pinBrewer(brewer, credential: credential, beanID: bean?.id)
                    } label: {
                        if brewer.id == brew.setup.brewerID { Label(brewer.name, systemImage: "checkmark") }
                        else { Text(brewer.name) }
                    }
                }
                if brew.brewers.isEmpty { Text("Add brewers in Pull Web") }
            } label: {
                chip(brew.brewer?.name ?? BrewMethod.label(brew.setup.method) ?? "Brewer")
            }
            .accessibilityLabel("Brewer")
            Menu {
                Button {
                    brew.pickRecipe(nil)
                } label: {
                    if brew.setup.recipeID == nil { Label("No recipe", systemImage: "checkmark") } else { Text("No recipe") }
                }
                ForEach(brew.recipes.filter { $0.archivedAt == nil || $0.id == brew.setup.recipeID }) { recipe in
                    Button {
                        brew.pickRecipe(recipe)
                    } label: {
                        if recipe.id == brew.setup.recipeID { Label(recipe.name, systemImage: "checkmark") }
                        else { Text(recipe.name) }
                    }
                }
            } label: {
                chip(brew.recipe?.name ?? (brew.setup.recipeText?.isEmpty == false ? "Recipe" : "No recipe"))
            }
            .accessibilityLabel("Recipe")
        }
        .disabled(!visit.active || brew.busy)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 1) }
            .foregroundStyle(Palette.text)
            .contentShape(Capsule())
    }
    #endif

    /// Problems only, in amber, as on Pull's ready screen.
    private var statusRow: some View {
        let problem: String? = if case let .failed(message) = brew.scale.state, credential != nil {
            message == "No scale found" ? "Scale not found" : message
        } else if brew.serverFailed, credential != nil {
            "Server offline"
        } else { nil }
        return Text(problem ?? " ")
            .font(.caption2)
            .foregroundStyle(Palette.amber)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(problem == nil)
    }

    /// Under the hold pill when it can't start, or what the scale is doing.
    @ViewBuilder private var readyContext: some View {
        if credential == nil {
            Text("Pair with Pull Web to brew").foregroundStyle(Palette.muted)
        } else if let message = brew.message {
            Text(message).foregroundStyle(Palette.amber)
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
                Text("BREW").font(.caption2).tracking(1.3).foregroundStyle(Palette.muted)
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

    /// "123.4 g / 250 g · 1:8.2": the scale now, the water target, the ratio so far.
    private var weightLine: some View {
        let weight = brew.run?.weightDg
        let target = brew.waterTargetG
        let dose = brew.run.flatMap { _ in brew.setup.doseDg }
        return VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(weight.map { "\(brewGrams($0)) g" } ?? (brew.scale.connected ? "0.0 g" : "No scale"))
                    .font(.system(size: metricSize * 0.36).monospacedDigit())
                    .foregroundStyle(dimmed ? Palette.muted : Palette.straw)
                if let target {
                    Text("/ \(brewWater(Int(target * 10))) g")
                        .font(.system(size: metricSize * 0.24).monospacedDigit())
                        .foregroundStyle(Palette.muted)
                }
            }
            if let weight, let ratio = brewRatio(waterDg: max(weight, 0), doseDg: dose), weight > 0 {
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
                VStack(spacing: 2) {
                    if let current {
                        Text(brew.cueText(current))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(dimmed ? Palette.muted : Palette.text)
                    }
                    if cues.indices.contains(next) {
                        Text("\(brewClock(cues[next].atS * 10)) \(brew.cueText(next))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Palette.muted)
                    }
                }
                .lineLimit(2)
                .padding(.top, 6)
            }
        }
    }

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
        let tap: (() -> Void)? = command == .start && visit.active && !dimmed ? { editDose() } : nil
        let swipe: ((CGSize) -> Void)? = command == .start && beans.count > 1 && !editingDose
            ? { select(index + ($0.width < 0 ? 1 : -1)) } : nil
        return HoldSurface(
            stopping: stopping, fullScreen: true, enabled: enabled, action: { perform(command) },
            tapExcludedArea: tap, selectBySwipe: swipe,
            tappedArea: tap == nil ? .null : doseTapArea, selectionID: bean?.id
        ) { holding in
            VStack(spacing: 0) {
                layout
                ZStack {
                    Color.clear
                    if enabled {
                        Button {
                            WKInterfaceDevice.current().play(stopping ? .stop : .start)
                            perform(command)
                        } label: {
                            Text(holding ? title : idleLabel).font(.footnote.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .handGestureShortcut(.primaryAction)
                        .accessibilityLabel(title)
                    } else if command == .start {
                        readyContext.font(.caption2)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(height: 20)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityActions {
            if enabled { Button(title) { confirming = command } }
        }
        #else
        return VStack(spacing: 0) {
            layout
            if enabled {
                HoldSurface(stopping: stopping, fullScreen: false, enabled: true, action: { perform(command) }) { holding in
                    Label {
                        Text(holding ? title : idleLabel)
                    } icon: {
                        if command == .start { BrewGlyph(outline: Palette.text, drop: Palette.straw, height: 17) }
                        else { Image(systemName: command == .stop ? "stop" : "xmark") }
                    }
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 248, height: 52)
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(title)
                .accessibilityAction { confirming = command }
                if command == .start {
                    readyContext.font(.caption2).lineLimit(1).frame(height: 18).padding(.top, 4)
                }
            } else if command == .start {
                ZStack {
                    Color.clear
                    readyContext.font(.footnote)
                }
                .frame(height: 52 + 22)
            } else {
                Color.clear.frame(height: 52).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        #endif
    }
}

/// The done screen for a brew (design/components.md "Brew done"): the time
/// big (m:ss), the details, the saved row, the curve strip with its time
/// axis and pours, a rating and note on the phone, and a visible Done. No
/// countdown: a brew's done screen waits for you.
struct BrewFinished: View {
    let brew: BrewController
    let metricSize: CGFloat
    let shownAt: Date
    var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var noteFocused: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: Date.now.timeIntervalSince(shownAt) > 6 || dimmed)) { timeline in
            let t = dimmed ? 10 : timeline.date.timeIntervalSince(shownAt)
            content(t)
        }
        .sensoryFeedback(.success, trigger: brew.saveStatus == .saved(withoutCurve: false) || brew.saveStatus == .saved(withoutCurve: true))
    }

    private func content(_ t: Double) -> some View {
        let finished = brew.finished
        let samples = finished?.samples ?? []
        let duration = finished?.durationDs ?? 0
        let facts = BrewFacts(samples: samples, stopDs: duration)
        return GeometryReader { geo in ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                Text(brewClock(duration))
                    .font(.system(size: metricSize).monospacedDigit())
                    .tracking(-metricSize * 0.02)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .accessibilityLabel("Brew time \(brewClock(duration))")
                Text(details)
                    .font(.system(size: Done.detailsSize))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
                    .padding(.top, Done.detailsGap)
                    .rise(t, at: 0.3, reduceMotion: reduceMotion)
                savedRow(t)
                    .frame(height: Done.savedLine)
                    .padding(.top, Done.savedGap)
                    .rise(t, at: 0.5, reduceMotion: reduceMotion)
                if let sub = status.sub {
                    Text(sub).font(.system(size: Done.subSize)).foregroundStyle(Palette.dim)
                        .lineLimit(2).padding(.top, 4)
                }
                if samples.count > 1 {
                    BrewCurveStrip(samples: samples, pours: facts.pours, marks: finished?.marks ?? [], endDs: duration,
                                   reveal: reduceMotion ? 1 : Done.linear(t, from: 0.5, over: 2.4),
                                   weightStroke: Done.weightStroke)
                        .frame(width: Done.strip.width, height: Done.strip.height + 17)
                        .padding(.top, Done.stripGap)
                        .environment(\.pullAccent, dimmed ? Palette.muted : Palette.straw)
                }
                #if os(iOS)
                rating
                    .padding(.top, 24)
                    .rise(t, at: 0.8, reduceMotion: reduceMotion)
                #endif
                Spacer(minLength: 16)
                actions
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, minHeight: geo.size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// "250 g water · 15.0 g in · 1:16.7, Kiamba Ridge".
    private var details: String {
        guard let brew = brew.finished else { return "" }
        var parts: [String] = []
        if let water = brew.waterDg { parts.append("\(brewWater(water)) g water") }
        if let dose = brew.doseDg { parts.append("\(brewGrams(dose)) g in") }
        if let ratio = brewRatio(waterDg: brew.waterDg, doseDg: brew.doseDg) { parts.append(brewRatioText(ratio)) }
        var line = parts.joined(separator: " · ")
        if let name = self.brew.finishedBeanName, !name.isEmpty { line += line.isEmpty ? name : ", \(name)" }
        return line
    }

    private var status: PullDoneStatus {
        #if os(watchOS)
        let device = "this watch"
        #else
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "this iPad" : "this phone"
        #endif
        if brew.storageFailed { return PullDoneStatus(text: "Couldn’t save the brew on \(device)") }
        switch brew.saveStatus {
        case .queued(retryNeeded: true):
            return PullDoneStatus(check: .local, text: "Saved on \(device)", sub: "Syncs when the server is back")
        case .queued(retryNeeded: false), nil:
            return PullDoneStatus(check: .local, text: "Saving")
        case .saved(let withoutCurve):
            return PullDoneStatus(check: .server, text: "Saved", sub: withoutCurve ? "Pull Web did not take the curve" : nil)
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
                .foregroundStyle(status.check == .server ? Palette.green : Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4), value: status)
    }

    #if os(iOS)
    @State private var ratingError: String?

    private var rating: some View {
        VStack(spacing: 10) {
            PullDropRating(rating: Binding(get: { brew.finishedRating }, set: { value in
                Task {
                    do { try await brew.rate(value); ratingError = nil }
                    catch { ratingError = PullWebError.message(error) }
                }
            }))
            TextField("Note", text: Binding(get: { brew.finishedNote }, set: { brew.finishedNote = $0 }), axis: .vertical)
                .lineLimit(1...4)
                .focused($noteFocused)
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.cardBorder) }
                .frame(maxWidth: 320)
            if let ratingError {
                Text(ratingError).font(.footnote).foregroundStyle(Palette.amber)
            }
        }
        .padding(.horizontal, 20)
    }
    #endif

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            if brew.storageFailed {
                Button("Retry saving", action: brew.save).pullGlassButton()
            }
            Button("Done") {
                #if os(iOS)
                noteFocused = false
                #endif
                brew.acknowledge()
            }
            .pullGlassButton()
            .disabled(dimmed)
            #if os(iOS)
            .keyboardShortcut(.defaultAction)
            #endif
        }
    }
}

#if os(iOS)
/// The next brew's numbers: a tap on the grams on the ready screen.
struct BrewSetupSheet: View {
    let brew: BrewController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: dose, in: 3...100, step: 0.1) {
                        LabeledContent("Coffee", value: "\(brewGrams(brew.setup.doseDg ?? 150)) g")
                    }
                    Stepper(value: water, in: 20...2000, step: 1) {
                        LabeledContent("Water", value: "\(brewWater(brew.setup.waterDg ?? 2500)) g")
                    }
                    LabeledContent("Ratio", value: brew.setup.ratio.map(brewRatioText) ?? "—")
                        .foregroundStyle(Palette.muted)
                } footer: {
                    Text("The water is the target; the scale measures what you pour.")
                }
                Section {
                    TextField("Grind", text: Binding(get: { brew.setup.grind ?? "" }, set: { brew.setup.grind = $0 }))
                    Stepper(value: temperature, in: 60...100, step: 0.5) {
                        LabeledContent("Water temperature",
                                       value: brew.setup.waterTempC.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) °C" } ?? "—")
                    }
                }
                Section {
                    Toggle("Start on first pour", isOn: Binding(get: { brew.startOnPour }, set: { brew.startOnPour = $0 }))
                } footer: {
                    Text("Hold to arm: the scale tares, and the clock starts when the weight rises past 2 g.")
                }
            }
            .navigationTitle("Next brew")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.selection, trigger: brew.setup.doseDg)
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
