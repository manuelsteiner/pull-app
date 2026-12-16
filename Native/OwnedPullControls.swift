import SwiftUI
#if os(watchOS)
import WatchKit
#else
import AVFoundation
#endif

struct OwnedPullControls: View {
    let observer: ShotStopperObserver
    let credential: PullWebCredential?
    var beans: [WebBean] = []
    var visible = true
    var cleaningMachineID: String? = nil
    #if os(watchOS)
    var openSettings: (() -> Void)? = nil
    #endif

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("pullLocalBeanSelections") private var storedSelections: Data = Data()
    /// When each pick was made (unix s): a shot pulled later, anywhere, wins.
    @AppStorage("pullLocalBeanSelectionTimes") private var storedSelectionTimes: Data = Data()
    #if os(watchOS)
    @Environment(\.isLuminanceReduced) private var dimmed
    @AppStorage("watchShowsPullCurve") private var showCurve = true
    private let metricSize: CGFloat = 46
    private let bagSize: CGFloat = 32
    #else
    private let dimmed = false
    private let showCurve = true
    private let metricSize: CGFloat = 86
    private let bagSize: CGFloat = 110
    #endif
    @State private var accessibilityBean: String?
    @State private var accessibilityTarget: Int?
    @State private var accessibilityCommand: StopperRunState.Command?
    @State private var shotBeanName: String?
    /// When the done screen appeared: its countdown runs on the wall clock,
    /// like the drop, so a lowered wrist or a background trip doesn't restart it.
    @State private var doneShownAt: Date?
    /// The done screen's curve once it was drawn, kept until the screen
    /// leaves: the capture behind it may change while the shot is saved.
    @State private var keptTrend: ShotTrend?
    @State private var issueArrivals: [Issue: Date] = [:]
    /// Issues as last read while the controls were watching. Kept across a
    /// Bluetooth release (wrist down) so a reconnect does not report them anew.
    @State private var knownIssues: Set<Issue>?
    @State private var issuesExpanded = false
    @State private var lastIssueLabel: String?
    @State private var issueAnnouncement = UUID()
    @State private var serverFailureFor: PullWebCredential?

    @State private var tankMachine: PullTankMachine?
    @State private var configuredMicra: PullTankMachine.Configured?
    @State private var tankMachineCredential: PullWebCredential?
    @State private var tankIdentityCheckedAt: Date?
    @State private var expiredTankReading: PullTankReading?
    @State private var tankInspection = MicraInspection()
    @State private var localTankReading: PullTankReading?
    @State private var localMicra: (status: PullMicraStatus, at: Date)?
    /// The coffee boiler from the last Bluetooth read, only while brewing.
    @State private var localBoiler: (boiler: OwnedStopperShot.Boiler, at: Date, machineID: String)?
    /// False from opening until the first Micra read of this visit is done
    /// (or 10 s pass): like the hub, start only once the machine was read, so
    /// the shot carries the boiler.
    @State private var boilerCheckDone = true
    @State private var micraTokenCache: (machineID: String, device: PullWebCredential, token: Data)?
    @State private var cloudMicra: WebMachine.Cloud?
    @State private var expiredMicraAt: Date?
    @State private var readyUntil: Date?
    @State private var wakeRequest: UUID?
    @State private var wakeMessage: String?
    @State private var confirmingWake = false
    private struct BagVisit: Equatable {
        let device: PullWebCredential
        let beanID: String
    }

    private struct BagPresentation: Equatable {
        let entry: BagVisit?
        let dragging: Bool
    }

    private struct ReadyBag {
        let visit: BagVisit
        let key: BeanArtworkKey
        let image: UIImage
        var fadeID: UUID?
    }

    @State private var readyBag: ReadyBag?
    @State private var skippedBagVisit: BagVisit?
    #if os(watchOS)
    @State private var draggingBeans = false
    #else
    @GestureState private var draggingBeans = false
    @State private var beanDragSettling: UUID?
    #endif
    @State private var targetTapArea: CGRect = .null
    @State private var cleaningProgram: ShotStopperObserver.CleaningProgram?

    private var tankReading: PullTankReading? {
        #if os(watchOS)
        if let relay = WatchPairingLink.shared.tankReading,
           relay.water(for: tankMachine, now: .now, reachable: WatchPairingLink.shared.reachable) != nil,
           relay.at > (localTankReading?.at ?? .distantPast) { return relay }
        #endif
        return localTankReading
    }

    private var tankWater: Bool? {
        guard let tankReading, expiredTankReading != tankReading, validMachineContext else { return nil }
        return tankReading.water(for: tankMachine, now: .now)
    }

    private var validMachineContext: Bool {
        guard visit.active, let credential, tankMachineCredential == credential,
              let tankIdentityCheckedAt else { return false }
        return (0..<PullTankReading.lifetime).contains(Date.now.timeIntervalSince(tankIdentityCheckedAt))
    }

    private var micraReading: (status: PullMicraStatus, at: Date)? {
        guard validMachineContext else { return nil }
        let now = Date.now
        let cloud: (status: PullMicraStatus, at: Date)? = if let cloudMicra,
           cloudMicra.isFreshForPull(at: now), let status = cloudMicra.pullStatus, let at = cloudMicra.at {
            (status, Date(timeIntervalSince1970: at))
        } else { nil }
        // Bluetooth is the machine itself; the cloud can lag behind it (still
        // "standby" after switching on), so a fresh local reading wins.
        if let localMicra, (0..<PullTankReading.lifetime).contains(now.timeIntervalSince(localMicra.at)) {
            return localMicra
        }
        return cloud
    }

    /// How old a boiler reading may be when a shot starts. Longer than the
    /// hub's 30 s (`BOILER_FRESH_MS`): the hub reads every 10 s, a watch only
    /// while it's up, and a shot only starts once the Micra is ready, so a
    /// reading from the last two minutes is still the boiler at the pull.
    private static let boilerLifetime: TimeInterval = 120

    /// The coffee boiler a shot started now is saved with: Bluetooth (current
    /// and target), else the cloud's target, machine on, for this machine.
    private var boilerForPull: OwnedStopperShot.Boiler? {
        guard let machine = configuredMicra, tankMachineCredential == credential else { return nil }
        let now = Date.now
        if let localBoiler, localBoiler.machineID == machine.id,
           (0..<Self.boilerLifetime).contains(now.timeIntervalSince(localBoiler.at)) {
            return localBoiler.boiler
        }
        return Self.cloudBoiler(cloudMicra, now: now)
    }

    private static func cloudBoiler(_ cloud: WebMachine.Cloud?, now: Date) -> OwnedStopperShot.Boiler? {
        guard let cloud, cloud.connected, cloud.error == nil, let at = cloud.at,
              (-1..<boilerLifetime).contains(now.timeIntervalSince1970 - at),
              cloud.status?.mode == "BrewingMode",
              let target = cloud.coffeeBoiler?.target, target.isFinite else { return nil }
        return .init(current: nil, target: target)
    }

    /// No reading when the shot started: ask the cloud now. The target
    /// doesn't move during a shot, so it is still the shot's.
    private func fillBoilerFromCloud() {
        guard let device = credential, let machine = configuredMicra else { return }
        Task {
            let cloud = await readCloud(device, machineID: machine.id)
            let boiler = Self.cloudBoiler(cloud, now: .now)
            if let boiler { observer.supplyBoiler(boiler) }
        }
    }

    private var micraStatus: PullMicraStatus? {
        guard let reading = micraReading, expiredMicraAt != reading.at else { return nil }
        return reading.status
    }

    private var machineBlocksStart: Bool {
        tankWater == false || micraStatus?.blocksStart == true || wakeRequest != nil
    }

    private enum Issue: String, CaseIterable {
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
    }

    private struct DoneCountdown: Equatable {
        let shownAt: Date?
        let observing: Bool
    }

    private struct Visit: Equatable {
        let active: Bool
        let device: PullWebCredential?
    }

    private var visit: Visit {
        Visit(active: visible && scenePhase == .active, device: credential)
    }

    private var machineVisit: Visit {
        Visit(active: visit.active && !dimmed, device: credential)
    }

    private var selectionKey: String? {
        return credential.map { "\($0.origin.absoluteString) \($0.deviceID)" }
    }

    private var selections: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: storedSelections)) ?? [:]
    }

    private var selectionTimes: [String: Double] {
        (try? JSONDecoder().decode([String: Double].self, from: storedSelectionTimes)) ?? [:]
    }

    /// The picked bag, unless a shot was pulled after the pick (then that
    /// bag, as on the hub); without a pick, `WebBean.carouselStart`.
    private var index: Int {
        guard let selectionKey, let id = selections[selectionKey],
              let picked = beans.firstIndex(where: { $0.id == id }) else { return WebBean.carouselStart(beans) }
        if let last = WebBean.lastPulled(beans), let pulledAt = beans[last].lastPulledAt,
           Double(pulledAt) > selectionTimes[selectionKey] ?? 0 { return last }
        return picked
    }

    private var bean: WebBean? { beans.isEmpty ? nil : beans[index] }
    private var result: Bool { observer.capture.phase == .complete || observer.capture.phase == .interrupted }
    private var running: Bool { observer.capture.isCapturing || observer.awaitingCommandConfirmation || observer.ownsRunningShot }
    private var beanTarget: Int? {
        guard let goal = bean?.targetG, (10...200).contains(goal) else { return nil }
        return goal
    }
    private var canStart: Bool {
        guard let beanTarget else { return false }
        return visit.active && !dimmed && observer.canStartRemote && observer.canApplyTarget(beanTarget) &&
            !machineBlocksStart && boilerCheckDone
    }
    private var canStop: Bool {
        return visit.active && !dimmed && observer.canStopRemote
    }
    private var green: Color { Color(red: 0.663, green: 0.788, blue: 0.643) }
    private var amber: Color { Color(red: 0.89, green: 0.65, blue: 0.36) }

    private var cleaningScreen: PullCleaningView? {
        if observer.externalCleaning?.active == true,
           observer.ownedCleaning == nil, observer.startingCleaning == nil { return nil }
        guard cleaningMachineID != nil || observer.startingCleaning != nil ||
              observer.ownedCleaning != nil || observer.cleaningResult != nil else { return nil }
        return PullCleaningView(observer: observer, selection: $cleaningProgram,
                                startEnabled: canStartCleaning, stopEnabled: visit.active && !dimmed,
                                start: startCleaning, stop: stopCleaning, close: closeCleaning)
    }

    private var canStartCleaning: Bool {
        (cleaningMachineID == nil || configuredMicra?.id == cleaningMachineID) &&
            observer.canStartCleaning && visit.active && !dimmed && validMachineContext && !machineBlocksStart
    }

    private func startCleaning(_ program: ShotStopperObserver.CleaningProgram) {
        guard canStartCleaning, let machine = configuredMicra, let credential else { return }
        observer.startCleaning(program, machineID: machine.id, credential: credential) {
            self.visit.active && !self.dimmed && self.validMachineContext && !self.machineBlocksStart &&
                self.configuredMicra == machine && self.credential == credential
        }
    }

    private func stopCleaning() {
        guard visit.active, !dimmed, observer.canStopCleaning else { return }
        observer.drive(.stopCleaning) { self.visit.active && !self.dimmed }
    }

    private func closeCleaning() {
        observer.dismissCommandFeedback()
        observer.dismissCleaningResult()
        cleaningProgram = nil
        if cleaningMachineID != nil { dismiss() }
    }

    private var readyShown: Bool {
        cleaningScreen == nil && observer.externalCleaning?.active != true && !running && !result
    }

    private var controlContent: some View {
        Group {
            if let screen = cleaningScreen {
                screen
            } else if let cleaning = observer.externalCleaning, cleaning.active {
                ObservedCleaningStatus(cleaning: cleaning)
            } else if running {
                runningScreen
            } else if result {
                doneScreen
            } else {
                VStack(spacing: 0) {
                    #if os(watchOS)
                    if openSettings != nil {
                        WatchReadyHeader { statusRow }
                    }
                    #endif
                    if case let .standby(current) = micraStatus {
                        standbyScreen(current: current)
                    } else {
                        readyScreen
                    }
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
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(dimmed ? Palette.muted : Palette.text)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(watchOS)
        .toolbarVisibility(openSettings != nil && readyShown ? .visible : .hidden, for: .navigationBar)
        #endif
        #if os(iOS)
        .overlay {
            if running, cleaningScreen == nil, observer.externalCleaning?.active != true { liveCurve }
        }
        #endif
        .background(Palette.background)
        .onChange(of: artworkRoster, initial: true) { _, roster in
            guard cleaningMachineID == nil, !roster.isEmpty else { return }
            let priority = nearbyArtwork
            ReadyBeanArtwork.shared.preload(priority + roster.filter { !priority.contains($0) })
        }
        .task(id: visit) { await maintainVisit(visit) }
        .onChange(of: running) { _, now in if now { startComparison() } }
        .task(id: machineVisit) { await monitorTank(machineVisit) }
        .task(id: visit) {
            guard visit.active, let device = visit.device else { return }
            while !Task.isCancelled {
                await observer.outbox.flushCare(device)
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: tankReading) {
            guard let reading = tankReading else { return }
            let remaining = reading.at.addingTimeInterval(PullTankReading.lifetime).timeIntervalSinceNow
            do { try await Task.sleep(for: .seconds(max(0, min(remaining, PullTankReading.lifetime)))) }
            catch { return }
            expiredTankReading = reading
        }
        .task(id: micraReading?.at) {
            guard let at = micraReading?.at else { return }
            do { try await Task.sleep(for: .seconds(max(0, at.addingTimeInterval(PullTankReading.lifetime).timeIntervalSinceNow))) }
            catch { return }
            expiredMicraAt = at
        }
        .onChange(of: micraStatus) { previous, current in
            if case .heating = previous, current == .ready, visit.active, !dimmed, !running, !result {
                readyUntil = .now.addingTimeInterval(3.5)
                playCue(.success)
            } else if current != .ready {
                readyUntil = nil
            }
        }
        .task(id: readyUntil) {
            guard let until = readyUntil else { return }
            do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) } catch { return }
            readyUntil = nil
        }
        .task(id: wakeRequest) {
            if let request = wakeRequest { await wakeMicra(request) }
        }
        .onChange(of: beanTarget, initial: true) { _, target in observer.preferGoal(target, beanID: bean?.id) }
        .onChange(of: bean?.id) { _, id in observer.preferGoal(beanTarget, beanID: id) }
        .onChange(of: visit.active, initial: true) { _, active in
            if !active { wakeRequest = nil }
            observer.controlViewVisible(active)
            observer.controlSceneActive(active)
        }
        #if os(watchOS)
        .onChange(of: dimmed) { _, reduced in
            observer.luminanceChanged(reduced)
            if reduced {
                tankInspection.cancel()
                wakeRequest = nil
            }
        }
        #endif
        .onChange(of: credential) { _, _ in
            wakeRequest = nil
            serverFailureFor = nil
            if !observer.controlExecution { observer.disconnect(failure: false) }
        }
        .onDisappear {
            wakeRequest = nil
            observer.controlViewVisible(false)
            knownIssues = nil
            issueArrivals = [:]
        }
        .onChange(of: issues, initial: true) { _, current in
            guard visit.active, !dimmed, !result, !running else { return }
            let previous = knownIssues ?? []
            knownIssues = current
            let added = current.subtracting(previous)
            issueArrivals = issueArrivals.filter { current.contains($0.key) }
            for issue in added { issueArrivals[issue] = .now }
            if !added.isEmpty {
                if !issuesExpanded || issueLabel(for: previous) != issueLabel(for: current) {
                    announceIssues()
                }
                playCue(.problem)
            } else if current != previous,
                      previous.subtracting(current) != [.water] || tankWater == true {
                playCue(.resolved)
            }
        }
        .task(id: issueArrivals) {
            guard let earliest = issueArrivals.values.min() else { return }
            do { try await Task.sleep(for: .seconds(max(0, earliest.addingTimeInterval(3).timeIntervalSinceNow))) }
            catch { return }
            issueArrivals = issueArrivals.filter { Date.now.timeIntervalSince($0.value) < 3 }
        }
        .task(id: issueAnnouncement) {
            guard issuesExpanded else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            issuesExpanded = false
        }
        .onChange(of: visit.active) { _, active in
            if !active {
                issueArrivals = [:]
            } else {
                let added = issues.subtracting(knownIssues ?? [])
                for issue in added { issueArrivals[issue] = .now }
                knownIssues = issues
                if !added.isEmpty { announceIssues() }
            }
        }
        .onChange(of: observer.capture.phase) { _, phase in
            if phase == .complete, observer.captureOrigin == .local, visit.active, !dimmed {
                playCue(.success)
            }
        }
    }

    var body: some View {
        controlContent
        .alert("ShotStopper", isPresented: Binding(
            get: { observer.commandFeedback != nil && cleaningScreen == nil },
            set: { if !$0 { observer.dismissCommandFeedback() } }
        )) {
            Button("OK", role: .cancel) { observer.dismissCommandFeedback() }
        } message: {
            Text(observer.commandFeedback ?? "")
        }
        .confirmationDialog("Wake Micra?", isPresented: $confirmingWake) {
            Button("Wake Micra", action: requestWake)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(accessibilityCommand == .stop ? "Stop shot?" : "Start shot?", isPresented: Binding(
            get: { accessibilityCommand != nil },
            set: { if !$0 { accessibilityCommand = nil } }
        ), presenting: accessibilityCommand) { command in
            Button(command == .start ? "Start shot" : "Stop shot") { send(command, displayedTarget: accessibilityTarget, displayedBean: accessibilityBean) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func maintainVisit(_ visit: Visit) async {
        guard visit.active else { return }
        if let credential = visit.device {
            Task { await observer.outbox.flush(credential) }
        }
        var attempts = 0
        while !Task.isCancelled {
            if result || observer.pendingStorage != nil {
                attempts = 0
            } else if observer.observing {
                if observer.subscribed && !observer.connectionFailed { attempts = 0 }
                observer.resetUnconfirmedConnectionIfIdle()
                observer.syncPreferredGoal { !machineBlocksStart && cleaningMachineID == nil }
                observer.refreshReadiness()
            } else {
                attempts = min(attempts + 1, 5)
                observer.connectForControl(credential: visit.device)
                do { try await Task.sleep(for: .seconds(3 * attempts)) } catch { return }
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    private func monitorTank(_ visit: Visit) async {
        guard visit.active, let device = visit.device else {
            boilerCheckDone = true
            return
        }
        // The machine may have been switched on or off while the app was
        // away: show nothing old (the boiler reading stays for the shot).
        localMicra = nil
        boilerCheckDone = boilerForPull?.current != nil
        let cap = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { boilerCheckDone = true }
        }
        defer {
            cap.cancel()
            boilerCheckDone = true
        }
        let clock = ContinuousClock()
        var nextPoll = clock.now
        while !Task.isCancelled {
            let idle = !observer.controlExecution && !observer.controlBusy && wakeRequest == nil
            if clock.now >= nextPoll {
                nextPoll = clock.now.advanced(by: .seconds(10))
                if idle { await refreshMachine(device) }
                // Nothing to read over Bluetooth (no Micra, no token): don't wait.
                if configuredMicra == nil || tankMachine == nil { boilerCheckDone = true }
            } else if !boilerCheckDone, idle, let machine = tankMachine, observer.canInspectTank {
                // The ShotStopper just came up: read the Micra now, not at the next poll.
                await refreshLocalMicra(device, machine: machine)
            }
            // Until the first read is done, look again soon for the ShotStopper.
            let wake = boilerCheckDone ? nextPoll : min(nextPoll, clock.now.advanced(by: .milliseconds(250)))
            do { try await clock.sleep(until: wake) } catch { return }
        }
    }

    private func refreshMachine(_ device: PullWebCredential) async {
        let machines: [PullTankMachine.Configured]
        do {
            machines = try await PullWebAPI.settingsValue(device, path: ["machines"])
            guard !Task.isCancelled, credential == device, wakeRequest == nil else { return }
            serverFailureFor = nil
        } catch {
            guard !Task.isCancelled, credential == device else { return }
            if let error = error as? URLError {
                switch error.code {
                case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost,
                     .dnsLookupFailed, .networkConnectionLost, .timedOut:
                    serverFailureFor = device
                default: serverFailureFor = nil
                }
            } else if case let PullWebError.status(status) = error, (502...504).contains(status) {
                serverFailureFor = device
            } else {
                serverFailureFor = nil
            }
            return
        }
        let next = PullTankMachine.onlyMicra(machines)
        if configuredMicra != next || tankMachineCredential != device {
            localMicra = nil
            localBoiler = nil
            cloudMicra = nil
            updateTank(nil)
        }
        tankMachineCredential = device
        configuredMicra = next
        tankMachine = PullTankMachine.resolve(machines, origin: device.origin)
        tankIdentityCheckedAt = next == nil ? nil : .now
        guard let next, !observer.controlExecution, !observer.controlBusy else { return }
        // The cloud answers on its own: the Bluetooth read must not wait for it.
        let cloud = Task { await readCloud(device, machineID: next.id) }
        Task {
            let response = await cloud.value
            guard configuredMicra == next, wakeRequest == nil, credential == device else { return }
            if let response {
                if (response.at ?? 0) >= (cloudMicra?.at ?? 0) { cloudMicra = response }
            } else {
                cloudMicra = nil
            }
        }
        if let machine = tankMachine, observer.canInspectTank { await refreshLocalMicra(device, machine: machine) }
    }

    private func readCloud(_ device: PullWebCredential, machineID: String) async -> WebMachine.Cloud? {
        guard let path = try? PullWebAPI.machinePath(machineID, "settings") else { return nil }
        return try? await PullWebAPI.settingsValue(device, path: path, query: [.init(name: "fresh", value: "true")])
    }

    private func updateTank(_ reading: PullTankReading?) {
        localTankReading = reading
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone { WatchPairingLink.shared.publishTank(reading) }
        #endif
    }

    private func refreshLocalMicra(_ device: PullWebCredential, machine: PullTankMachine) async {
        let token: Data
        if let cached = micraTokenCache, cached.machineID == machine.id, cached.device == device {
            token = cached.token
        } else if let fetched = try? await PullWebAPI.micraToken(device, machineID: machine.id) {
            token = fetched
            micraTokenCache = (machine.id, device, fetched)
        } else {
            if !Task.isCancelled { updateTank(nil); localMicra = nil; boilerCheckDone = true }
            return
        }
        guard !Task.isCancelled, wakeRequest == nil, observer.canInspectTank else { return }
        tankInspection.start(expectedName: machine.advertisedName, token: token, tankAlongside: observer)
        defer { boilerCheckDone = true }
        while tankInspection.busy {
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { tankInspection.cancel(); return }
        }
        guard !Task.isCancelled, wakeRequest == nil, observer.canInspectTank else { return }
        guard let result = tankInspection.result else {
            micraTokenCache = nil
            updateTank(nil)
            localMicra = nil
            return
        }
        let readings = result.readings
        if readings.mode == "BrewingMode", let coffee = readings.coffee {
            localBoiler = (.init(current: coffee.current, target: coffee.target), result.at, machine.id)
        }
        localMicra = PullMicraStatus.reported(mode: readings.mode, current: readings.coffee?.current,
                                              target: readings.coffee?.target).map { ($0, result.at) }
        updateTank(readings.water.map { PullTankReading(machine: machine, hasWater: $0, at: result.at) })
    }

    private var canWake: Bool {
        return visit.active && !dimmed && observer.canInspectTank && tankWater != false &&
            wakeRequest == nil && micraStatus?.isStandby == true && cloudMicra?.canWakeFromPull(at: .now) == true
    }

    private func requestWake() {
        guard canWake else { return }
        tankInspection.cancel()
        wakeMessage = nil
        wakeRequest = UUID()
    }

    private func wakeMicra(_ request: UUID) async {
        defer { if wakeRequest == request { wakeRequest = nil } }
        guard let device = credential, let machine = configuredMicra else { return }
        do {
            let machines: [PullTankMachine.Configured] = try await PullWebAPI.settingsValue(device, path: ["machines"])
            guard PullTankMachine.onlyMicra(machines) == machine,
                  let fresh = await readCloud(device, machineID: machine.id),
                  fresh.canWakeFromPull(at: .now),
                  wakeRequest == request, !Task.isCancelled, visit.active, !dimmed,
                  observer.canInspectTank, tankWater != false else {
                if wakeRequest == request { wakeMessage = "Wake paused. Read the idle Micra again." }
                return
            }
            let response: WebMachine.Cloud = try await PullWebAPI.updateSettings(
                device, path: PullWebAPI.machinePath(machine.id, "settings"), method: "PUT", fields: ["power": true]
            )
            guard wakeRequest == request, !Task.isCancelled else { return }
            if response.isFreshForPull(at: .now), response.status?.mode == "BrewingMode" {
                localMicra = nil
                localBoiler = nil
                cloudMicra = response
            } else {
                wakeMessage = "Wake unconfirmed"
            }
        } catch {
            if wakeRequest == request, !Task.isCancelled { wakeMessage = "Wake unconfirmed" }
        }
    }

    /// Under the ready header (WatchReadyLayout), smaller on the smaller watches.
    #if os(watchOS)
    private var standbyMetricSize: CGFloat { WatchReadyLayout.metrics.gramsSize - 4 }
    #else
    private var standbyMetricSize: CGFloat { metricSize }
    #endif

    private func standbyScreen(current: Double?) -> some View {
        let enabled = canWake
        let label = wakeRequest != nil ? "Waking Micra…" : wakeMessage ?? (enabled ? "Hold to wake" : "Wake unavailable")
        let content = VStack(spacing: 5) {
            #if os(iOS)
            statusRow.frame(height: PhoneReadyLayout.statusHeight, alignment: .top)
            #endif
            Spacer(minLength: 0)
            PullPromptMark(outline: Palette.muted, height: bagSize < 40 ? 31 : 48)
            if let current { PullMetric(value: shotTime(current, digits: 0), unit: "°C", size: standbyMetricSize) }
            Text("Micra in standby").font(.footnote).foregroundStyle(Palette.muted)
            Spacer(minLength: 0)
        }
        #if os(watchOS)
        return HoldSurface(stopping: false, fullScreen: true, enabled: enabled, action: requestWake) { _ in
            VStack(spacing: 5) {
                content
                Text(label).font(.footnote.weight(.medium)).padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityAction(named: Text("Hold to wake")) { if enabled { confirmingWake = true } }
        .accessibilityIdentifier("pull-standby")
        #else
        return VStack(spacing: 0) {
            content
            if enabled {
                HoldSurface(stopping: false, fullScreen: false, enabled: true, action: requestWake) { _ in
                    Text(label).font(.subheadline.weight(.medium)).frame(width: 228, height: 52)
                }
                .accessibilityLabel("Hold to wake")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { confirmingWake = true }
            } else {
                Text(label).font(.footnote).foregroundStyle(Palette.muted).frame(height: 52)
            }
        }
        .padding(.vertical, 12)
        .accessibilityIdentifier("pull-standby")
        #endif
    }


    @ViewBuilder private var micraReadyLine: some View {
        if let readyUntil, readyUntil > .now, micraStatus == .ready {
            Text("Ready").font(.footnote).foregroundStyle(green)
        }
    }

    private var bagVisit: BagVisit? { bagVisit(for: bean) }

    private func bagVisit(for bean: WebBean?) -> BagVisit? {
        guard visit.active, !reduceMotion, !dimmed, let bean, let credential else { return nil }
        return BagVisit(device: credential, beanID: bean.id)
    }

    private func cachedBag(for bean: WebBean?) -> ReadyBag? {
        guard let entry = bagVisit(for: bean), skippedBagVisit != entry,
              let key = BeanArtworkKey(bean: bean, origin: entry.device.origin),
              let image = PullWebAPI.cachedThumbnail(origin: key.origin, path: key.path, cutout: key.cutout) else {
            return nil
        }
        return ReadyBag(visit: entry, key: key, image: image)
    }

    private var beanPaging: Bool {
        #if os(watchOS)
        draggingBeans
        #else
        draggingBeans || beanDragSettling != nil
        #endif
    }

    private func readyArtwork(for bean: WebBean?) -> ReadyBag? {
        if beanPaging, let bag = cachedBag(for: bean) { return bag }
        guard let readyBag, readyBag.visit == bagVisit, bean?.id == readyBag.visit.beanID,
              BeanArtworkKey(bean: bean, origin: credential?.origin) == readyBag.key else { return nil }
        return readyBag
    }

    private func presentReadyBag(_ presentation: BagPresentation) async {
        guard !Task.isCancelled else { return }
        guard let entry = presentation.entry,
              let key = BeanArtworkKey(bean: bean, origin: entry.device.origin) else {
            readyBag = nil
            skippedBagVisit = nil
            return
        }
        if skippedBagVisit != entry { skippedBagVisit = nil }
        if readyBag?.visit != entry { readyBag = cachedBag(for: bean) }
        ReadyBeanArtwork.shared.prioritize(key)
        do {
            if readyBag == nil {
                let bag: ReadyBag? = try await PullReadyBagTiming.waitForArtwork {
                    guard bagVisit == entry else { return nil }
                    return cachedBag(for: bean)
                }
                guard bagVisit == entry, skippedBagVisit != entry else { return }
                readyBag = bag
            }
            guard !presentation.dragging, readyBag?.visit == entry else { return }
            try await PullReadyBagTiming.waitForQuiet()
            guard bagVisit == entry, !beanPaging else { return }
            fadeReadyBag(for: entry)
        } catch { return }
    }

    private func fadeReadyBag(for entry: BagVisit) {
        guard readyBag?.visit == entry, readyBag?.fadeID == nil else { return }
        withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4)) {
            readyBag?.fadeID = UUID()
        }
    }

    private func tapReadyTarget() {
        guard !beanPaging else { return }
        if let bag = readyArtwork(for: bean) {
            skippedBagVisit = bag.visit
            fadeReadyBag(for: bag.visit)
        } else {
            skippedBagVisit = bagVisit
            toggleManual()
        }
    }

    private var readyScreen: some View {
        controls(.start, enabled: canStart, idleLabel: "Move paddle or hold to start") {
            #if os(watchOS)
            // The same layout as Brew's ready screen (WatchReadyLayout); the
            // header sits above, shared with the standby screen.
            carousel
            #else
            // The same rows as Brew's ready screen (PhoneReadyLayout): "Ready"
            // takes the chips' row, so it no longer moves the card either.
            VStack(spacing: 3) {
                statusRow.frame(height: PhoneReadyLayout.statusHeight, alignment: .top)
                Spacer(minLength: 0)
                carousel
                ZStack { micraReadyLine }
                    .frame(height: PhoneReadyLayout.extrasHeight)
                    .padding(.top, PhoneReadyLayout.extrasTop)
                Spacer(minLength: 0)
            }
            #endif
        }
        .accessibilityIdentifier("pull-ready")
        .task(id: BagPresentation(entry: bagVisit, dragging: beanPaging)) {
            await presentReadyBag(BagPresentation(entry: bagVisit, dragging: beanPaging))
        }
        #if os(iOS)
        .onChange(of: draggingBeans) { _, active in
            beanDragSettling = active ? nil : UUID()
        }
        .task(id: beanDragSettling) {
            guard let settling = beanDragSettling else { return }
            do { try await Task.sleep(for: PullReadyBagTiming.pageAnimation) } catch { return }
            if beanDragSettling == settling { beanDragSettling = nil }
        }
        #endif
        .task(id: readyBag?.fadeID) {
            guard let fadeID = readyBag?.fadeID else { return }
            do { try await Task.sleep(for: PullReadyBagTiming.morph) } catch { return }
            if readyBag?.fadeID == fadeID { readyBag = nil }
        }
        .onChange(of: observer.manualMode) { previous, current in
            if let previous, let current, previous != current {
                skippedBagVisit = bagVisit
                readyBag = nil
            }
        }
        .onDisappear {
            readyBag = nil
            skippedBagVisit = nil
            #if os(watchOS)
            draggingBeans = false
            #else
            beanDragSettling = nil
            #endif
        }
    }

    @ViewBuilder private var carousel: some View {
        #if os(watchOS)
        let content = WatchReadyCarousel {
            beanCard
        } dots: {
            if beans.count > 1 { dots }
        }
        .accessibilityAdjustableAction(adjust)
        if beans.count > 1 && visit.active && !dimmed && !observer.controlExecution {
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
                beanCard
            }
        }
        #endif
    }

    private var artworkRoster: [BeanArtworkKey] {
        guard visible else { return [] }
        return beans.compactMap { BeanArtworkKey(bean: $0, origin: credential?.origin) }
    }

    private var nearbyArtwork: [BeanArtworkKey] {
        guard let origin = credential?.origin else { return [] }
        return [index, index + 1, index - 1, index + 2, index - 2].compactMap { position in
            guard beans.indices.contains(position) else { return nil }
            return BeanArtworkKey(bean: beans[position], origin: origin)
        }
    }

    private var beanCard: some View { card(bean) }

    private func readyTarget(_ bean: WebBean?) -> Int? {
        bean?.targetG.flatMap { (10...200).contains($0) ? $0 : nil }
    }

    /// The target, or the bag over it; a tap shows the target or arms a manual pull.
    private func targetButton(_ bean: WebBean?, size: CGFloat) -> some View {
        let target = readyTarget(bean)
        let bag = readyArtwork(for: bean)
        return Button(action: tapReadyTarget) {
            PullReadyTargetSlot(showsBag: bag != nil && bag?.fadeID == nil) {
                if let bag { Image(uiImage: bag.image).resizable().scaledToFit() }
            } grams: {
                PullMetric(value: target.map(String.init) ?? "—", unit: "g", size: size)
                    .foregroundStyle(observer.manualMode == true ? Palette.muted : Palette.text)
            }
        }
        .buttonStyle(.plain)
    }

    private func targetAccessibility(_ button: some View, bean: WebBean?) -> some View {
        let target = readyTarget(bean)
        let bag = readyArtwork(for: bean)
        return button
            .disabled(!visit.active || dimmed || bean?.id != self.bean?.id ||
                      (bag == nil && (!observer.canToggleManual || (target == nil && observer.manualMode != true))))
            .accessibilityLabel(target.map { "Target \($0) grams" } ?? "Target weight")
            .accessibilityValue(observer.manualMode == true ? "Manual" : "Controlled")
            .accessibilityHint(bag != nil ? "Show target weight" :
                                observer.manualMode == true ? "Return to controlled pull" : "Arm manual pull")
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { targetTapArea = $0 }
    }

    /// "ShotStopper at 36 g" when the Stopper holds another target; on the
    /// watch, "Ready" for a moment after the Micra heats up.
    @ViewBuilder private func targetLine(_ bean: WebBean?) -> some View {
        if let current = observer.targetGrams, current != readyTarget(bean) {
            Text("ShotStopper at \(current) g")
                .font(.caption2).foregroundStyle(Palette.muted)
        } else {
            #if os(watchOS)
            if let readyUntil, readyUntil > .now, micraStatus == .ready {
                Text("Ready").font(.caption2).foregroundStyle(green)
            }
            #endif
        }
    }

    #if os(watchOS)
    /// Brew's card with the target in place of the dose (WatchReadyCard).
    private func card(_ bean: WebBean?) -> some View {
        WatchReadyCard(name: bean?.name ?? "Pull", origin: bean?.origin) {
            targetAccessibility(targetButton(bean, size: WatchReadyLayout.metrics.gramsSize)
                .frame(width: WatchReadyLayout.slotWidth), bean: bean)
        } line: {
            targetLine(bean)
        }
    }
    #else
    /// Brew's card with the target in place of the dose (PhoneReadyCard).
    private func card(_ bean: WebBean?) -> some View {
        PhoneReadyCard(name: bean?.name ?? "Pull", origin: bean?.origin) {
            targetAccessibility(targetButton(bean, size: metricSize + 4).frame(maxWidth: 240), bean: bean)
        } line: {
            targetLine(bean)
        } detail: {
            if let bean {
                let dose = bean.doseDg.map { "\(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double($0) / 10)) g in" }
                let grind = bean.lastGrind.flatMap { $0.isEmpty ? nil : "grind \($0)" }
                let setup = [dose, grind].compactMap { $0 }.joined(separator: " · ")
                if !setup.isEmpty { Text(setup) }
            }
        }
    }
    #endif

    private func toggleManual() {
        guard visit.active, !dimmed, observer.canToggleManual, let armed = observer.manualMode,
              armed || beanTarget != nil else { return }
        observer.drive(.manual(!armed)) { self.visit.active && !self.dimmed }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(max(0, min(index - 3, beans.count - 7))..<min(beans.count, max(7, index + 4)), id: \.self) { position in
                Circle().fill(position == index ? Palette.crema : Palette.muted.opacity(0.45))
                    .frame(width: 4, height: 4)
            }
        }
        .accessibilityLabel("Bean \(index + 1) of \(beans.count)")
    }

    #if os(watchOS)
    private func swipe(_ translation: CGSize) {
        select(index + (translation.width < 0 ? 1 : -1))
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: select(index + 1)
        case .decrement: select(index - 1)
        @unknown default: break
        }
    }
    #endif

    private func select(_ position: Int) {
        guard !observer.controlExecution, let selectionKey, beans.indices.contains(position), position != index else { return }
        var updated = selections
        updated[selectionKey] = beans[position].id
        var times = selectionTimes
        times[selectionKey] = Date.now.timeIntervalSince1970
        if let data = try? JSONEncoder().encode(updated), let timeData = try? JSONEncoder().encode(times) {
            skippedBagVisit = nil
            readyBag = cachedBag(for: beans[position])
            storedSelectionTimes = timeData
            storedSelections = data
        }
    }

    private var issues: Set<Issue> {
        var current: Set<Issue> = []
        if observer.connectionFailed { current.formUnion([.stopper, .scale]) }
        if tankWater == false { current.insert(.water) }
        if observer.scaleConnected == false { current.insert(.scale) }
        if credential != nil, serverFailureFor == credential { current.insert(.server) }
        // A released or still connecting ShotStopper has no reading yet; that
        // is not a fix. Keep what was last read until a new reading replaces it.
        guard let known = knownIssues, !observer.connectionFailed else { return current }
        if !observer.subscribed, known.contains(.stopper) { current.formUnion([.stopper, .scale]) }
        if observer.scaleConnected == nil, known.contains(.scale), !known.contains(.stopper) {
            current.insert(.scale)
        }
        return current
    }

    private var startContext: String? {
        if observer.machineBusy { return "Machine busy" }
        if credential == nil { return issues.isEmpty ? "Pair with Pull Web to start" : nil }
        return PullActionPrompt.ready(subscribed: observer.subscribed, idle: observer.runIsIdle,
                                      blocked: machineBlocksStart || observer.connectionFailed,
                                      scaleReady: observer.scaleReady, manual: observer.manualMode,
                                      target: observer.targetGrams, canStart: canStart)
    }

    private func announceIssues() {
        issuesExpanded = true
        issueAnnouncement = UUID()
    }

    private func issueLabel(for issues: Set<Issue>) -> String? {
        if issues.count == 1 { return issues.first?.title }
        if issues.contains(.water) { return Issue.water.title }
        return issues.isEmpty ? nil : "Connection issues"
    }

    private var statusRow: some View {
        let active = Issue.allCases.filter { issues.contains($0) }
        let label = issueLabel(for: issues)
        let showLabel = label != nil && (issuesExpanded || issues.contains(.water))
        return Button(action: announceIssues) {
            // Brew's problem line sits in the same text row (PullReadyStatus).
            PullReadyStatus(text: label ?? lastIssueLabel ?? " ", showsText: showLabel, iconSize: issueIconSize,
                            fade: reduceMotion || dimmed ? nil : .easeInOut(duration: 0.25)) {
                ForEach(active, id: \.self) { issue in
                    issueGlyph(issue)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.caption2)
        .foregroundStyle(amber)
        .allowsHitTesting(!active.isEmpty)
        .accessibilityHidden(active.isEmpty)
        .accessibilityLabel(active.map(\.title).joined(separator: ", "))
        .accessibilityIdentifier("pull-issues")
        .onChange(of: label, initial: true) { _, value in
            if let value { lastIssueLabel = value }
        }
    }

    #if os(watchOS)
    private var issueIconSize: CGFloat { WatchReadyLayout.metrics.iconSize }
    #else
    private let issueIconSize = PhoneReadyLayout.iconSize
    #endif

    private func issueGlyph(_ issue: Issue) -> some View {
        TimelineView(.animation(paused: reduceMotion || dimmed || issueArrivals[issue] == nil)) { context in
            let elapsed = issueArrivals[issue].map { context.date.timeIntervalSince($0) } ?? 3
            Image(issue.icon).resizable().scaledToFit()
                .frame(width: issueIconSize, height: issueIconSize)
                .opacity(reduceMotion || dimmed ? 1 : Self.issueOpacity(elapsed))
        }
    }

    private static func issueOpacity(_ elapsed: TimeInterval) -> Double {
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

    @ViewBuilder private var startActionContext: some View {
        if case let .heating(current, target) = micraStatus {
            let text = if let current, let target, current.isFinite, target.isFinite {
                "Heating \(shotTime(current, digits: 0)) → \(shotTime(target, digits: 0)) °C"
            } else {
                "Heating"
            }
            Label {
                Text(text).monospacedDigit()
            } icon: {
                Image("PullMachineHeating").accessibilityHidden(true)
            }
            .foregroundStyle(Palette.crema)
        } else if let startContext {
            Text(startContext).foregroundStyle(Palette.muted)
        }
    }

    private var runningScreen: some View {
        controls(.stop, enabled: canStop, idleLabel: observer.targetGrams.map { "\($0) g or hold to stop" } ?? "Hold to stop") {
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                Text(observer.captureOrigin == .local ? "PULL" : observer.awaitingCommandConfirmation ? "STARTING" : "OBSERVED")
                    .font(.caption2).tracking(1.3).foregroundStyle(Palette.muted)
                PullPaddleClock(
                    presentation: observer.paddleShot,
                    showsHint: observer.captureOrigin == .external && observer.capture.phase == .brewing &&
                        visit.active && !dimmed && !observer.awaitingCommandConfirmation,
                    dimmed: dimmed, metricSize: metricSize,
                    settledPrompt: observer.captureOrigin == .external && observer.capture.phase == .brewing
                        ? observer.observationPrompt : nil
                ) { date in
                    observer.finishedDuration.map { Double($0) / 10 }
                        ?? observer.startedShotAt.map { max(0, (observer.stoppedShotAt ?? date).timeIntervalSince($0)) }
                        ?? observer.capture.samples.last?.point.seconds
                }
                if observer.captureOrigin == .local, let shotBeanName { Text(shotBeanName).font(.caption) }
                if observer.capture.phase == .waitingForYield {
                    Text("Waiting for final yield").font(.caption2).foregroundStyle(Palette.muted)
                } else if observer.awaitingCommandConfirmation {
                    Text(observer.connection).font(.caption2).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier("pull-running")
    }

    /// The bag's previous shot, for the time's difference late in the
    /// countdown (hub: Compare pull times). Taken when the shot starts, from
    /// the cached bean and then a fresh read of it, so it is never this shot.
    @State private var previousShotDuration: Int?
    @State private var comparisonBeanID: String?

    private func startComparison() {
        // The bean on screen: a start from here uses it, and the hub pulls
        // paddle shots with the same shared pick.
        let id = bean?.id
        comparisonBeanID = id
        previousShotDuration = id.flatMap { id in beans.first { $0.id == id }?.lastShotDs }
        guard let id, let credential else { return }
        Task {
            guard let fresh = try? await PullWebAPI.lastShot(credential, beanID: id),
                  comparisonBeanID == id, running else { return }
            previousShotDuration = fresh.lastShotDs
        }
    }

    /// Only when the shot's bag is the one compared with.
    private var comparedDuration: Int? {
        guard let comparisonBeanID, observer.captureOrigin != .unconfirmed else { return nil }
        if observer.captureOrigin == .local, observer.shotBeanID != comparisonBeanID { return nil }
        return previousShotDuration
    }

    private var doneScreen: some View {
        let duration = observer.finishedDuration
        var details: [String] = []
        if case let .measured(weight) = observer.capture.finalYield {
            details.append(shotTime(Double(weight) / 10) + " g")
        }
        let doneBean = observer.captureOrigin == .local ? shotBeanName : nil
        let liveTrend = duration.flatMap { observer.capture.doneTrend(duration: $0) }
        let trend = showCurve ? liveTrend ?? keptTrend : nil
        let retryNeeded = observer.finishedShotSaveStatus == .queued(retryNeeded: true)
        return PullFinishedShot(duration: duration, details: details.joined(separator: ", "), bean: doneBean,
                                status: finishedShotStatus, trend: trend, previous: comparedDuration,
                                metricSize: metricSize,
                                countsDown: !observer.storageFailed && !retryNeeded,
                                shownAt: doneShownAt ?? .now,
                                dimmed: dimmed,
                                back: observer.acknowledgeResult) {
            if observer.storageFailed {
                Button("Retry saving", action: observer.savePendingCapture)
                    .pullGlassButton()
            }
            if let credential, retryNeeded {
                Button("Sync pending shots") { Task { await observer.outbox.flush(credential) } }
                    .pullGlassButton()
                Button("Back to Pull", action: observer.acknowledgeResult)
                    .pullGlassButton()
            }
        }
        .accessibilityIdentifier("pull-done")
        .onAppear { doneShownAt = .now }
        .onDisappear {
            doneShownAt = nil
            keptTrend = nil
        }
        .onChange(of: liveTrend != nil, initial: true) { _, drawn in
            if drawn { keptTrend = liveTrend }
        }
        // Back to ready when the drop is empty, as on the hub (it keeps
        // draining with the wrist down). Waits while the shot is still being
        // read and saved over Bluetooth, then goes back at once if it's late.
        .task(id: DoneCountdown(shownAt: doneShownAt, observing: observer.observing)) {
            guard let shownAt = doneShownAt, !observer.observing,
                  observer.capture.phase == .complete, !observer.storageFailed else { return }
            let left = 7.1 - Date.now.timeIntervalSince(shownAt)
            if left > 0 {
                do { try await Task.sleep(for: .seconds(left)) } catch { return }
            }
            if observer.finishedShotSaveStatus != .queued(retryNeeded: true) {
                observer.acknowledgeResult()
            }
        }
    }

    #if os(iOS)
    /// The live curve, placed where the done screen's strip will be.
    private var liveCurve: some View {
        let weights = observer.capture.weightSegments
        let rates = ShotCurve.smoothedFlow(for: weights)
        return GeometryReader { geo in
            VStack(spacing: 6) {
                if !observer.capture.samples.isEmpty {
                    PullLiveCurve(weight: weights, flow: rates)
                        .frame(width: PullCurveStrip.size.width, height: PullCurveStrip.size.height)
                    if let sample = observer.capture.samples.last {
                        HStack {
                            Text("\(shotTime(sample.point.grams)) g").foregroundStyle(Palette.crema)
                            Spacer()
                            Text(rates.last?.last.map { "\(shotTime($0.gramsPerSecond)) g/s" } ?? "Flow unavailable")
                                .foregroundStyle(Palette.muted)
                        }
                        .frame(width: PullCurveStrip.size.width)
                    }
                } else if observer.capture.isCapturing {
                    Text("Waiting for scale samples").foregroundStyle(Palette.muted)
                }
            }
            .font(.caption2.monospacedDigit())
            .frame(width: geo.size.width)
            .padding(.top, geo.size.height / 2 + PullCurveStrip.topFromCentre)
        }
        .allowsHitTesting(false)
    }
    #endif

    /// The saved row (design/components.md, "Saved row states"): whoever
    /// started the shot saves it, and the check turns green when the server has it.
    private var finishedShotStatus: PullDoneStatus {
        #if os(watchOS)
        let device = "this watch"
        #else
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "this iPad" : "this phone"
        #endif
        if observer.storageFailed { return PullDoneStatus(text: "Couldn’t save the shot on \(device)") }
        if observer.capture.phase == .interrupted { return PullDoneStatus(text: observer.connection) }
        switch observer.captureOrigin {
        case .local:
            switch observer.finishedShotSaveStatus {
            case .queued(retryNeeded: true):
                return PullDoneStatus(check: .local, text: "Saved on \(device)", sub: "Syncs when the server is back")
            case .queued(retryNeeded: false), nil:
                return PullDoneStatus(check: .local, text: "Saving")
            case .saved(let withoutCurve):
                return PullDoneStatus(check: .server, text: "Saved", sub: withoutCurve ? "Pull Web did not take the curve" : nil)
            }
        case .unconfirmed: return PullDoneStatus(text: "Ownership unconfirmed")
        case .external, .none: return PullDoneStatus(check: .local, text: "The hub saves it")
        }
    }

    private func controls<Content: View>(_ command: StopperRunState.Command, enabled: Bool, idleLabel: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        let layout = content()
        let displayedTarget = beanTarget
        let displayedBean = bean?.id
        let title = command == .stop ? "Hold to stop" : "Hold to start"
        #if os(watchOS)
        let sendCommand: () -> Void = { send(command, displayedTarget: displayedTarget, displayedBean: displayedBean) }
        let bag = readyArtwork(for: bean)
        let tapTarget: (() -> Void)? = if command == .start && visit.active && !dimmed {
            if let bag {
                { if readyArtwork(for: bean)?.visit == bag.visit { tapReadyTarget() } }
            } else if observer.canToggleManual {
                { if readyArtwork(for: bean) == nil { tapReadyTarget() } }
            } else { nil }
        } else { nil }
        let swipeBeans: ((CGSize) -> Void)? = if command == .start && beans.count > 1 { { swipe($0) } } else { nil }
        return HoldSurface(
            stopping: command == .stop, fullScreen: true, enabled: enabled,
            action: sendCommand,
            tapExcludedArea: tapTarget, selectBySwipe: swipeBeans,
            swipeChanged: swipeBeans == nil ? nil : { draggingBeans = $0 },
            tappedArea: tapTarget == nil ? .null : targetTapArea, selectionID: displayedBean
        ) { holding in
            VStack(spacing: 0) {
                layout
                if command == .start || enabled {
                    ZStack {
                        Color.clear
                        if enabled {
                            // Double tap (Series 9, Ultra 2 and later) runs the watch's primary action:
                            // this visible label. Touches go to the hold surface above it.
                            Button {
                                WKInterfaceDevice.current().play(command == .stop ? .stop : .start)
                                sendCommand()
                            } label: {
                                Text(holding ? title : idleLabel).font(.footnote.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .handGestureShortcut(.primaryAction)
                            .accessibilityLabel(title)
                        } else {
                            startActionContext.font(.caption2)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(height: 20)
                    .padding(.bottom, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityActions {
            if enabled {
                Button(title) {
                    accessibilityBean = displayedBean
                    accessibilityTarget = displayedTarget
                    accessibilityCommand = command
                }
            }
        }
        #else
        return VStack(spacing: 0) {
            layout
            if enabled {
                HoldSurface(stopping: command == .stop, fullScreen: false, enabled: true, action: { send(command, displayedTarget: displayedTarget, displayedBean: displayedBean) }) { holding in
                    Label(holding ? title : idleLabel, systemImage: command == .start ? "drop" : "stop")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: 248, height: PhoneReadyLayout.pillHeight)
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(title)
                .accessibilityAction { accessibilityBean = displayedBean; accessibilityTarget = displayedTarget; accessibilityCommand = command }
                if command == .start {
                    // Brew's line under the pill: the same space, so the card sits alike.
                    Color.clear.frame(height: PhoneReadyLayout.contextTop + PhoneReadyLayout.contextHeight)
                        .accessibilityHidden(true)
                }
            } else if command == .start {
                ZStack {
                    Color.clear
                    startActionContext.font(.footnote)
                }
                .frame(height: PhoneReadyLayout.pillHeight + PhoneReadyLayout.contextTop + PhoneReadyLayout.contextHeight)
            } else {
                Color.clear.frame(height: 52).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        #endif
    }

    private func send(_ command: StopperRunState.Command, displayedTarget: Int?, displayedBean: String?) {
        guard command == .start ? canStart : canStop else { return }
        if command == .start {
            guard beanTarget == displayedTarget, bean?.id == displayedBean else { return }
            shotBeanName = bean?.name
        }
        let device = credential
        let boiler = command == .start ? boilerForPull : nil
        if command == .start, boiler == nil { fillBoilerFromCloud() }
        observer.drive(command, beanID: displayedBean, target: displayedTarget, boiler: boiler) {
            visit.active && !dimmed && credential == device && (command != .start || !machineBlocksStart)
        }
    }

    private enum Cue { case problem, resolved, success }

    private func playCue(_ cue: Cue) {
        #if os(watchOS)
        WKInterfaceDevice.current().play(cue == .problem ? .failure : .success)
        #else
        PullFeedback.shared.play(cue == .problem ? "problem" : cue == .resolved ? "resolved" : "success")
        #endif
    }
}

#if os(iOS)
/// The app's cue sounds (the hub's): ambient, so they follow the silent switch.
@MainActor final class PullFeedback {
    static let shared = PullFeedback()
    private var player: AVAudioPlayer?

    func play(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav") else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            player = try AVAudioPlayer(contentsOf: url)
            player?.play()
        } catch { return }
    }
}
#endif

struct BeanArtworkKey: Hashable {
    let origin: URL
    let path: String
    let cutout: Bool

    init?(bean: WebBean?, origin: URL?) {
        guard let bean, let origin, let path = bean.artwork?.url else { return nil }
        self.origin = origin
        self.path = path
        cutout = bean.cutout != nil
    }
}

struct PullCarouselArtwork: View {
    let bean: WebBean?
    let origin: URL?
    let size: CGFloat
    @State private var artwork: (BeanArtworkKey, UIImage)?

    var body: some View {
        let key = BeanArtworkKey(bean: bean, origin: origin)
        #if os(watchOS)
        let image = key.flatMap { ReadyBeanArtwork.shared.image($0) }
        #else
        let image = key.flatMap { key in
            if let artwork, artwork.0 == key { return artwork.1 }
            return PullWebAPI.cachedThumbnail(origin: key.origin, path: key.path, cutout: key.cutout)
        }
        #endif
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image("BeanBag").resizable().scaledToFit().foregroundStyle(Palette.muted)
                    .padding(size * 0.22)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: key) {
            #if os(watchOS)
            if let key { ReadyBeanArtwork.shared.prioritize(key) }
            #else
            guard let key else { artwork = nil; return }
            guard let image = try? await PullWebAPI.thumbnail(origin: key.origin, path: key.path, cutout: key.cutout),
                  !Task.isCancelled else { return }
            artwork = (key, image)
            #endif
        }
    }
}

struct ObservedCleaningStatus: View {
    let cleaning: ExternalCleaningObservation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(cleaning.program.title).font(.headline)
            Text(detail).font(.footnote).foregroundStyle(Palette.muted)
            if let cycle = cleaning.cycleLabel {
                Text(cycle).font(.footnote.monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch cleaning.phase {
        case .waterOn: "Observed · Water on"
        case .pause: "Observed · Pause"
        case .ended: "Program no longer active · Outcome unknown"
        case .disconnected: "Observation disconnected · Outcome unknown"
        }
    }
}

