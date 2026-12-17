import CoreBluetooth
import Observation
#if os(watchOS)
import OSLog
#endif

@MainActor
enum PullBluetoothVisit {
    // Weak ownership lets the radio become available if a client is released.
    private static weak var owner: AnyObject?

    private static weak var auxiliary: MicraInspection?

    static func acquireTank(_ client: MicraInspection, alongside observer: ShotStopperObserver) -> Bool {
        guard owner === observer, auxiliary == nil, observer.canInspectTank else { return false }
        auxiliary = client
        return true
    }

    static func cancelTank(for observer: ShotStopperObserver) {
        guard owner === observer else { return }
        auxiliary?.cancel()
    }

    static func acquire(_ client: AnyObject) -> Bool {
        guard owner == nil else { return false }
        owner = client
        return true
    }

    static func release(_ client: AnyObject) {
        if auxiliary === client { auxiliary = nil }
        if owner === client { owner = nil }
    }
}

@MainActor
@Observable
final class ShotStopperObserver: NSObject {
    #if os(iOS)
    let liveActivity = PullLiveActivity()
    #endif

    private(set) var connection = "Disconnected"
    private(set) var observing = false
    private(set) var connectionFailed = false
    private(set) var commandFeedback: String?
    private(set) var paddleShot = PaddleShotPresentation()
    private var observedRemoteShot = false
    private var requestedObservedTarget = false
    private var observedTarget: Int?

    var observationPrompt: String? {
        if observedRemoteShot { return "Started on another device" }
        if paddleShot.hasConfirmedLatch {
            return observedTarget.map { "Stopping at \($0) g" }
        }
        // FF16 is sampled by the firmware at shot start. A later FF16 value
        // alone cannot establish that an unattributed shot is manual.
        if paddleShot.isKnownManual { return "Timing" }
        return nil
    }

    private func readObservedTargetIfLatched() {
        guard paddleShot.hasConfirmedLatch, !requestedObservedTarget,
              let peripheral, let characteristic = remoteFields[0xFF11] else { return }
        requestedObservedTarget = true
        peripheral.readValue(for: characteristic)
    }

    private var paddleReduced = false

    private var paddleEligible: Bool {
        controlActive && controlVisible && !paddleReduced && !ownsRunningShot && pendingCommand == nil
    }

    private(set) var capture = StopperCapture()
    var subscribed: Bool { observing && baseline == .done }

    typealias CleaningProgram = ExternalCleaningObservation.Program

    enum CleaningResult: Equatable {
        case completed(CleaningProgram), stopped(CleaningProgram), unconfirmed
    }


    private struct CareContext {
        let id = String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(15))
        let machineID: String
        let credential: PullWebCredential
    }

    private var careContext: CareContext?
    private var cleaningIssuedAt: ContinuousClock.Instant?
    private var cleaningWriteConfirmed = false
    private var queuedCleaningAnswer: Data?
    private(set) var ownedCleaning: OwnedCleaningRun?
    private(set) var cleaningPhaseStartedAt: Date?
    private(set) var cleaningResult: CleaningResult?
    private var pendingCareStorage: (OwnedCareRun, PullWebCredential)?
    var careStorageFailed: Bool { pendingCareStorage != nil }

    var startingCleaning: CleaningProgram? {
        let command = pendingCommand?.command ?? preflight
        if case .clean(let program) = command { return program }
        return nil
    }

    private(set) var externalCleaning: ExternalCleaningObservation?
    private(set) var runIsIdle = false
    var machineBusy: Bool { subscribed && runCounter != nil && !runIsIdle }
    private(set) var captureOrigin = StopperCaptureOrigin.none
    var awaitingCommandConfirmation: Bool { pendingCommand != nil }

    private(set) var targetGrams: Int?
    private(set) var remoteReady = false
    private(set) var ownsRunningShot = false
    private(set) var pendingStorage: OwnedStopperShot?
    private(set) var storageFailed = false
    private var finishedShotID: String?
    let outbox = OwnedShotOutbox()
    private var shotCredential: PullWebCredential?
    var finishedShotSaveStatus: OwnedShotOutbox.ShotStatus? {
        guard capture.phase == .complete, captureOrigin == .local, !storageFailed,
              let finishedShotID, let shotCredential else { return nil }
        return outbox.status(for: finishedShotID, credential: shotCredential)
    }
    private var controlActive = false
    private var controlVisible = false
    var startedShotAt: Date? { startedAt }
    /// The bean this device started the shot with.
    var shotBeanID: String? { beanID }
    private(set) var stoppedShotAt: Date?
    var finishedDuration: Int? { duration }
    private var beanID: String?
    /// The boiler reading the controls had when this device started the shot.
    private var boiler: OwnedStopperShot.Boiler?
    /// The machine the controls drove when this device started the shot
    /// (nil when they don't know: the hub picks).
    private var machineID: String?
    private var commandInhibited = false
    private var preflightCounter: UInt8?
    private var requestedTarget: Int?
    private var goalOnly = false
    private var preferredGoal: Int?
    private var preferredBeanID: String?
    private var preferredSince = ContinuousClock.now
    private var attemptedPreferredGoal = false
    private var applyingTarget = false
    private var verifyingTarget = false
    private var preflightGoal: Int?
    private var runCounter: UInt8?
    private var remoteFields: [UInt16: CBCharacteristic] = [:]
    private var preflight: StopperRunState.Command?
    private var readQueue: [UInt16] = []
    private var pendingCommand: (command: StopperRunState.Command, counter: UInt8)?
    private var remoteTimeout: Task<Void, Never>?
    private var ownedCounter: UInt8?
    private var startedAt: Date?
    private var issuedAt: Date?
    private var duration: Int?
    private var waitingForDuration = false
    private var manualStop = false
    private var permitCommand: (() -> Bool)?

    private enum ManualWrite { case writing, readingBack }
    private var manualWrite: ManualWrite?

    var canToggleManual: Bool {
        controlActive && controlVisible && subscribed && runIsIdle && capture.phase == .ready &&
            (manualMode == true || (manualMode == false && scaleReady == true)) &&
            !controlBusy && !controlExecution && !commandInhibited && (readQueue.isEmpty || refreshingReadiness) &&
            remoteFields[0xFF16]?.properties.contains(.write) == true
    }

    /// The routine re-read of values already known. It doesn't take start or
    /// manual away: a command given meanwhile waits for it, then runs its own check.
    private var refreshingReadiness: Bool { preflight == nil && remoteReady && !readQueue.isEmpty }
    private var deferredDrive: (() -> Void)?

    var controlBusy: Bool { pendingCommand != nil || preflight != nil || waitingForDuration }
    func canApplyTarget(_ target: Int) -> Bool {
        target == targetGrams || remoteFields[0xFF11]?.properties.contains(.write) == true
    }

    var controlExecution: Bool { startingCleaning != nil || ownedCleaning != nil || pendingCommand != nil || ownsRunningShot || capture.isCapturing || externalCleaning?.active == true }
    /// Pull's screen shows a run or its result: the Pull | Brew switch hides.
    var pullScreenBusy: Bool {
        controlExecution || controlBusy || capture.phase == .complete || capture.phase == .interrupted ||
            cleaningResult != nil
    }
    func preferGoal(_ goal: Int?, beanID: String?) {
        preferredBeanID = beanID
        guard preferredGoal != goal else { return }
        preferredGoal = goal
        preferredSince = .now
        attemptedPreferredGoal = false

    }

    func syncPreferredGoal(whileAllowed: @escaping () -> Bool) {
        guard whileAllowed(), controlActive, controlVisible, let goal = preferredGoal, canStartRemote,
              !attemptedPreferredGoal, preferredSince.duration(to: .now) >= .milliseconds(700) else { return }
        attemptedPreferredGoal = true
        guard goal != targetGrams else { return }
        drive(.start, target: goal, applyOnly: true) { [weak self] in self?.preferredGoal == goal && whileAllowed() }
    }

    var canStartRemote: Bool {
        shotCredential != nil && cleaningResult == nil && runIsIdle && capture.phase == .ready && remoteReady &&
            (readQueue.isEmpty || refreshingReadiness) && targetGrams != nil && scaleReady == true && manualMode == false && !controlBusy && !commandInhibited
    }
    var canStopRemote: Bool {
        ownsRunningShot && capture.phase == .brewing &&
            externalCleaning?.active != true && !controlBusy && !commandInhibited
    }

    var canStartCleaning: Bool {
        shotCredential != nil && subscribed && runIsIdle && runCounter != nil &&
            capture.phase == .ready && readQueue.isEmpty && !controlBusy && !commandInhibited &&
            !controlExecution && pendingCareStorage == nil
    }

    var canStopCleaning: Bool {
        ownedCleaning?.program != .timedFlush &&
            ownedCleaning != nil && !controlBusy && !commandInhibited
    }

    func startCleaning(_ program: CleaningProgram, machineID: String, credential: PullWebCredential,
                       whileAllowed: @escaping () -> Bool) {
        guard canStartCleaning, shotCredential == credential, whileAllowed(),
              (try? PullWebAPI.machinePath(machineID)) != nil else { return }
        cleaningResult = nil
        careContext = CareContext(machineID: machineID, credential: credential)
        drive(.clean(program), whileAllowed: whileAllowed)
    }

    func dismissCleaningResult() {
        guard !careStorageFailed else { return }
        cleaningResult = nil
    }

    func savePendingCare() {
        guard let (record, credential) = pendingCareStorage else { return }
        do {
            try outbox.enqueue(record, credential: credential)
            pendingCareStorage = nil
            Task { await outbox.flushCare(credential) }
        } catch {
            // Keep the record and its original credentials available for a local save retry.
        }
    }

    private func endCleaning(_ result: CleaningResult) {
        deadline?.cancel()
        deadline = nil
        ownedCleaning = nil
        cleaningPhaseStartedAt = nil
        cleaningIssuedAt = nil
        careContext = nil
        cleaningResult = result
    }

    private func consumeOwnedCleaning(_ run: StopperRunState) {
        guard var cleaning = ownedCleaning else { return }
        let previous = cleaning.progress
        switch cleaning.receive(run) {
        case .running:
            ownedCleaning = cleaning
            if previous != cleaning.progress { cleaningPhaseStartedAt = .now }
        case .completed:
            let program = cleaning.program
            let minimum = Int(program.onSeconds) * Int(program.count) + Int(program.offSeconds) * (Int(program.count) - 1)
            guard let context = careContext, let issued = cleaningIssuedAt,
                  issued.duration(to: .now) >= .seconds(minimum) else {
                endCleaning(.unconfirmed)
                return
            }
            let record = OwnedCareRun(id: context.id, machineID: context.machineID, kind: program.careKind,
                                      at: Int(Date.now.timeIntervalSince1970), cycles: Int(program.count),
                                      durationS: Int(issued.duration(to: .now).components.seconds))
            endCleaning(.completed(program))
            pendingCareStorage = (record, context.credential)
            savePendingCare()
        case .unconfirmed:
            endCleaning(.unconfirmed)
        }
    }

    func connectForControl(credential: PullWebCredential?) {
        guard !observing, pendingStorage == nil else { return }
        shotCredential = credential
        connect()
    }

    var canInspectTank: Bool {
        controlActive && controlVisible && subscribed && runIsIdle && capture.phase == .ready && !controlBusy
    }

    private func cancelTankInspection() {
        PullBluetoothVisit.cancelTank(for: self)
    }

    func controlSceneActive(_ active: Bool) {
        controlActive = active
        if !active {
            paddleShot.clear()
            cancelTankInspection()
        }
    }

    func controlViewVisible(_ visible: Bool) {
        controlVisible = visible
        if !visible {
            paddleShot.clear()
            cancelTankInspection()
            if observing, !controlExecution { disconnect("Bluetooth released.", failure: false) }
        }
    }

    func dismissCommandFeedback() { commandFeedback = nil }

    func savePendingCapture() {
        guard let pendingStorage, let credential = shotCredential else { return }
        do {
            try outbox.enqueue(pendingStorage, credential: credential)
            finishedShotID = pendingStorage.id
            self.pendingStorage = nil
            storageFailed = false
            Task { await outbox.flush(credential) }
        } catch {
            storageFailed = true
        }
    }

    /// A boiler reading that arrived after this device started the shot
    /// (the cloud's target), kept unless the shot already has one.
    func supplyBoiler(_ reading: OwnedStopperShot.Boiler) {
        guard boiler == nil, pendingStorage == nil, ownsRunningShot || awaitingCommandConfirmation else { return }
        boiler = reading
    }

    func drive(_ command: StopperRunState.Command, beanID: String? = nil, target: Int? = nil,
               boiler: OwnedStopperShot.Boiler? = nil, machineID: String? = nil, applyOnly: Bool = false,
               whileAllowed: @escaping () -> Bool) {
        guard whileAllowed() else { return }
        if refreshingReadiness {
            deferredDrive = { [weak self] in
                self?.drive(command, beanID: beanID, target: target, boiler: boiler, machineID: machineID,
                            applyOnly: applyOnly, whileAllowed: whileAllowed)
            }
            return
        }
        switch command {
        case .start:
            guard canStartRemote, let target, (10...200).contains(target),
                  preferredGoal == target, applyOnly || preferredBeanID == beanID,
                  target == targetGrams || remoteFields[0xFF11]?.properties.contains(.write) == true else { return }
            requestedTarget = target
            applyingTarget = false
            verifyingTarget = false
            preflightGoal = nil
            if !applyOnly {
                self.beanID = beanID
                self.boiler = boiler
                self.machineID = machineID
            }
        case .stop:
            guard canStopRemote else { return }
        case .clean:
            guard canStartCleaning, careContext != nil else { return }
        case .stopCleaning:
            guard canStopCleaning else { return }
        case .manual(let armed):
            guard canToggleManual, manualMode == !armed else { return }
        }
        if !applyOnly { commandFeedback = nil }
        cancelTankInspection()
        goalOnly = applyOnly
        permitCommand = whileAllowed
        preflightCounter = runCounter
        preflight = command
        remoteReady = false
        switch command {
        case .start: readQueue = [0xFF15, 0xFF16, 0xFF12, 0xFF11, 0xFF18]
        case .stop, .clean: readQueue = [0xFF12, 0xFF18]
        case .stopCleaning: readQueue = [0xFF18]
        case .manual: readQueue = [0xFF12, 0xFF16, 0xFF18]
        }
        connection = applyOnly ? "Checking the bean target…" : "Checking ShotStopper…"
        setRemoteTimeout()
        readNextRemoteField()
    }

    func resetUnconfirmedConnectionIfIdle() {
        guard commandInhibited, observing, !controlExecution else { return }
        disconnect("Bluetooth released after an unconfirmed command.", failure: false)
    }

    func controlBackgrounded() {
        if observing && !controlExecution { disconnect("Bluetooth released in the background.", failure: false) }
    }

    private func readNextRemoteField() {
        guard let id = readQueue.first, let field = (id == 0xFF12 ? status : remoteFields[id]), let peripheral else {
            disconnect("Remote shot telemetry is unavailable.")
            return
        }
        peripheral.readValue(for: field)
    }

    private func setRemoteTimeout() {
        remoteTimeout?.cancel()
        remoteTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.remoteCheckTimedOut()
        }
    }

    private func remoteCheckTimedOut() {
        if manualWrite != nil {
            manualMode = nil
            failPreflight("ShotStopper did not confirm the manual mode change.")
        } else if applyingTarget {
            disconnect("ShotStopper did not confirm the target write.")
        } else if pendingCommand != nil {
            loseCommandCertainty()
        } else if waitingForDuration {
            disconnect(captureOrigin == .external ? "External shot observed. Extraction time unavailable."
                       : "Extraction time unavailable. The shot was not saved.")
        } else {
            if preflight == nil {
                targetGrams = nil
                scaleReady = nil
                manualMode = nil
            }
            failPreflight("ShotStopper did not answer the readiness check.")
        }
    }

    private func loseCommandCertainty() {
        #if os(iOS)
        liveActivity.end()
        #endif
        if startingCleaning != nil || ownedCleaning != nil { endCleaning(.unconfirmed) }
        queuedCleaningAnswer = nil
        remoteTimeout?.cancel()
        pendingCommand = nil
        commandInhibited = true
        captureOrigin = .unconfirmed
        connection = "Command outcome unknown. Check the machine. Pull will not retry."
        commandFeedback = connection
        if capture.phase == .complete { saveCaptureIfReady() }
    }

    private func failPreflight(_ message: String) {
        if preflight != nil, !goalOnly { commandFeedback = message }
        if case .clean = preflight { careContext = nil }
        remoteTimeout?.cancel()
        readQueue.removeAll()
        deferredDrive = nil
        preflight = nil
        manualWrite = nil
        applyingTarget = false
        verifyingTarget = false
        permitCommand = nil
        remoteReady = subscribed && !capture.isCapturing && !commandInhibited
        connection = message
    }

    private func consumeRemoteValue(_ id: UInt16, packet: Data?) {
        if id == 0xFF18 {
            let run = packet.flatMap(StopperRunState.init)
            observedRemoteShot = run?.remoteShot == true
            paddleShot.receive(run, at: .now, eligible: paddleEligible)
            readObservedTargetIfLatched()
        }
        if id == 0xFF16 {
            let mode = Self.manualState(packet)
            paddleShot.manualReadback(mode, at: .now)
        }

        if id == 0xFF16, manualWrite == .readingBack, case .manual(let armed) = preflight {
            manualMode = Self.manualState(packet)
            let confirmed = manualMode == armed && runIsIdle && preflightCounter == runCounter && capture.phase == .ready
            if !confirmed { manualMode = nil }
            if confirmed { preflight = nil }
            failPreflight(confirmed ? "Connected" : "ShotStopper did not confirm the manual mode change.")
            return
        }
        if id == 0xFF16, readQueue.first != id, manualWrite == nil {
            manualMode = Self.manualState(packet)
        }

        if id == 0xFF11, requestedObservedTarget, paddleShot.hasConfirmedLatch,
           let packet, packet.count == 1, let grams = packet.first, (10...200).contains(grams) {
            observedTarget = Int(grams)
        }

        if id == 0xFF13, waitingForDuration {
            waitingForDuration = false
            guard let duration = StopperRunState.word(packet), duration > 0 else {
                disconnect(captureOrigin == .external ? "External shot observed. Extraction time unavailable."
                       : "Extraction time unavailable. The shot was not saved.")
                return
            }
            self.duration = duration
            saveCaptureIfReady()
            return
        }

        if id == 0xFF18 {
            if packet.flatMap(StopperRunState.init)?.idle != true { cancelTankInspection() }
            runIsIdle = false
        }
        if id == 0xFF18, let packet, let run = StopperRunState(packet) {
            let wasTracing = capture.isCapturing
            if runCounter == nil, !wasTracing { deadline?.cancel() }
            runIsIdle = run.idle
            runCounter = run.counter
            connectionFailed = false
            if case .manual = preflight, !run.idle || run.counter != preflightCounter {
                if manualWrite != nil { manualMode = nil }
                failPreflight("ShotStopper state changed while setting manual mode.")
            }
            if preflight == .start, !run.idle {
                failPreflight("ShotStopper became busy.")
            }
            if run.idle && !wasTracing && !remoteReady && !controlBusy { refreshReadiness() }
            let previous = externalCleaning
            externalCleaning = ExternalCleaningObservation.update(previous, with: run)
            if let cleaning = externalCleaning, cleaning.active, startingCleaning == nil, ownedCleaning == nil {
                if previous?.active != true {
                    if preflight != nil { failPreflight("A cleaning program is running.") }
                    if pendingCommand != nil || ownsRunningShot { loseCommandCertainty() }
                    setDeadline(.seconds(300), message: "Cleaning observation timed out.")
                }
                return
            }
            if previous?.active == true, ownedCleaning == nil {
                if !controlVisible {
                    disconnect("Bluetooth released.", failure: false)
                    return
                }
                deadline?.cancel()
            }
        }

        if id == 0xFF18, let pending = pendingCommand {
            guard let packet, let run = StopperRunState(packet) else { loseCommandCertainty(); return }
            let answer = run.answer(to: pending.command, after: pending.counter)
            if pending.command.isCleaning, !cleaningWriteConfirmed {
                guard answer != .waiting else { return }
                if answer == .ambiguous || (queuedCleaningAnswer != nil && queuedCleaningAnswer != packet) {
                    loseCommandCertainty()
                } else {
                    queuedCleaningAnswer = packet
                }
                return
            }
            switch answer {
            case .waiting: return
            case .ambiguous: loseCommandCertainty()
            case .refused(let code):
                remoteTimeout?.cancel()
                pendingCommand = nil
                remoteReady = pending.command.startsRun && run.idle && !capture.isCapturing
                if pending.command == .stop && run.remoteShot { ownedCounter = run.counter }
                if case .clean = pending.command {
                    careContext = nil
                    cleaningIssuedAt = nil
                }
                if pending.command == .stopCleaning { endCleaning(.unconfirmed) }
                let reasons = [1: "busy", 2: "paddle on", 3: "scale unavailable", 4: "manual mode", 5: "unsupported command"]
                connection = "ShotStopper refused the command: \(reasons[Int(code)] ?? "unknown reason")."
                commandFeedback = pending.command == .start ? PullActionPrompt.startRefusal(code) : connection
            case .accepted:
                remoteTimeout?.cancel()
                pendingCommand = nil
                switch pending.command {
                case .manual: break
                case .clean(let program):
                    guard let cleaning = OwnedCleaningRun(program: program, after: pending.counter, accepted: run) else {
                        endCleaning(.unconfirmed)
                        return
                    }
                    ownedCleaning = cleaning
                    cleaningPhaseStartedAt = .now
                    connection = "Cleaning started from this device."
                    setDeadline(.seconds(300), message: "Cleaning observation timed out.")
                case .stopCleaning:
                    if let program = ownedCleaning?.program { endCleaning(.stopped(program)) }
                    else { endCleaning(.unconfirmed) }
                case .start:
                    ownsRunningShot = true
                    captureOrigin = .local
                    startedAt = issuedAt
                    ownedCounter = run.counter
                    connection = "Shot started from this device."
                    #if os(iOS)
                    if let startedAt, let targetGrams, stoppedShotAt == nil {
                        liveActivity.begin(startedAt: startedAt, targetGrams: targetGrams, sample: capture.samples.last)
                    }
                    #endif
                case .stop:
                    manualStop = true
                    ownedCounter = run.counter
                    connection = "Stop confirmed. Waiting for final yield."
                }
                saveCaptureIfReady()
            }
            return
        }

        if id == 0xFF18, ownedCleaning != nil, preflight == nil {
            if let packet, let run = StopperRunState(packet) { consumeOwnedCleaning(run) }
            else { loseCommandCertainty() }
            return
        }

        consumeReadiness(id, packet: packet)
        guard let action = preflight, readQueue.first == id else {
            if id == 0xFF18, let packet, let run = StopperRunState(packet) {
                if ownsRunningShot, run.counter != ownedCounter {
                    loseCommandCertainty()
                } else if run.remoteShot && !ownsRunningShot {
                    showExternalStart()
                }
            }
            return
        }
        guard let packet else { failPreflight("Could not read current ShotStopper readiness."); return }
        readQueue.removeFirst()
        switch id {
        case 0xFF11:
            guard packet.count == 1, let grams = packet.first, (10...200).contains(grams) else {
                targetGrams = nil
                failPreflight("ShotStopper has no valid target."); return
            }
            targetGrams = Int(grams)
            if verifyingTarget && targetGrams != requestedTarget {
                failPreflight("ShotStopper did not retain the bean target.")
                return
            }
            preflightGoal = Int(grams)
        case 0xFF15:
            scaleConnected = packet.count == 1 ? packet.first.map { $0 & 1 != 0 } : nil
            guard packet.count == 1, let flags = packet.first, flags & 0x03 == 0x03 else {
                scaleReady = packet.count == 1 ? false : nil
                failPreflight("Connect the scale and wait for a weight reading."); return
            }
        case 0xFF16:
            if case .manual(let armed) = action {
                manualMode = Self.manualState(packet)
                guard manualMode == !armed else {
                    failPreflight("Manual mode changed. Tap the target again.")
                    return
                }
                break
            }
            guard packet == Data([0]) else {
                manualMode = packet.count == 1 ? true : nil
                failPreflight("Cancel manual mode before starting."); return
            }
        case 0xFF12:
            guard let current = StopperStatus(packet),
                  (action.startsRun) ? (current == .idle || current == .completed) : current == .brewing else {
                failPreflight("ShotStopper status changed before the command."); return
            }
            lastStatus = current
        case 0xFF18:
            guard let run = StopperRunState(packet), let peripheral, let commandField = remoteFields[0xFF17],
                  controlActive, controlVisible, permitCommand?() == true else { failPreflight("Command cancelled before sending."); return }
            if case .manual = action {
                guard run.idle, run.counter == preflightCounter, capture.phase == .ready,
                      let field = remoteFields[0xFF16], field.properties.contains(.write) else {
                    failPreflight("ShotStopper is not idle.")
                    return
                }
                manualWrite = .writing
                setRemoteTimeout()
                peripheral.writeValue(action.packet, for: field, type: .withResponse)
                return
            }
            if action == .start {
                guard preferredGoal == requestedTarget, goalOnly || preferredBeanID == beanID else {
                    failPreflight("Bean changed. Hold again to start."); return
                }
                guard run.idle, run.counter == preflightCounter,
                      lastStatus == .idle || lastStatus == .completed, capture.phase == .ready else {
                    failPreflight("ShotStopper is not idle."); return
                }
                guard let requestedTarget, let preflightGoal else {
                    failPreflight("The bean target could not be verified."); return
                }
                if preflightGoal != requestedTarget {
                    guard !verifyingTarget, let goal = remoteFields[0xFF11], goal.properties.contains(.write) else {
                        failPreflight("ShotStopper did not apply the bean target."); return
                    }
                    applyingTarget = true
                    connection = "Setting the bean target…"
                    setRemoteTimeout()
                    peripheral.writeValue(Data([UInt8(requestedTarget)]), for: goal, type: .withResponse)
                    return
                }
            } else if action == .stop {
                guard ownsRunningShot, run.remoteShot, run.counter == ownedCounter, lastStatus == .brewing else {
                    failPreflight("The locally started shot is no longer confirmed active."); return
                }
            } else if action == .stopCleaning {
                guard ownedCleaning?.canStop(run) == true else {
                    failPreflight("The locally started cleaning run is no longer confirmed active.")
                    consumeOwnedCleaning(run)
                    return
                }
            } else {
                guard run.idle, run.counter == preflightCounter, capture.phase == .ready,
                      lastStatus == .idle || lastStatus == .completed else {
                    failPreflight("ShotStopper is not idle."); return
                }
                cleaningIssuedAt = .now
            }
            if goalOnly {
                failPreflight("Connected")
                return
            }
            preflight = nil
            permitCommand = nil
            pendingCommand = (action, run.counter)
            if action.isCleaning {
                cleaningWriteConfirmed = false
                queuedCleaningAnswer = nil
            }
            if action == .start { issuedAt = .now }
            connection = action.startsRun ? "Waiting for start confirmation…" : "Waiting for stop confirmation…"
            setRemoteTimeout()
            peripheral.writeValue(action.packet, for: commandField, type: .withResponse)
            return
        default: break
        }
        readNextRemoteField()
    }

    private(set) var scaleReady: Bool?
    private(set) var scaleConnected: Bool?
    private(set) var manualMode: Bool?

    private static func manualState(_ packet: Data?) -> Bool? {
        guard let packet, packet.count == 1, let byte = packet.first, byte <= 1 else { return nil }
        return byte == 1
    }

    func refreshReadiness() {
        guard subscribed, runIsIdle, capture.phase == .ready,
              readQueue.isEmpty, !controlBusy, !controlExecution, !commandInhibited else { return }
        readQueue = [0xFF11, 0xFF15, 0xFF16]
        setRemoteTimeout()
        readNextRemoteField()
    }

    private func consumeReadiness(_ id: UInt16, packet: Data?) {
        guard preflight == nil, readQueue.first == id else { return }
        switch id {
        case 0xFF11:
            targetGrams = packet.flatMap { value in
                guard value.count == 1, let grams = value.first, (10...200).contains(grams) else { return nil }
                return Int(grams)
            }
        case 0xFF15:
            scaleConnected = packet.flatMap { $0.count == 1 ? $0.first.map { $0 & 1 != 0 } : nil }
            scaleReady = packet.flatMap { $0.count == 1 ? $0.first.map { $0 & 3 == 3 } : nil }
        case 0xFF16:
            manualMode = Self.manualState(packet)
        default: break
        }
        readQueue.removeFirst()
        if readQueue.isEmpty {
            remoteTimeout?.cancel()
            remoteReady = runIsIdle && capture.phase == .ready
            if remoteReady, connection == "Reading ShotStopper…" || connection == "Watching a shot from another controller." {
                connection = "Connected"
            }
            if let deferred = deferredDrive {
                deferredDrive = nil
                deferred()
            }
        } else {
            readNextRemoteField()
        }
    }

    func acknowledgeResult() {
        guard !observing else { return }
        capture = StopperCapture()
        captureOrigin = .none
        finishedShotID = nil
    }

    private func showExternalStart() {
        guard capture.phase == .ready || capture.phase == .waitingForBaseline else { return }
        capture.joinInProgress(waitingForYield: false)
        if captureOrigin == .none { captureOrigin = .external }
        remoteReady = false
        connection = "Watching a shot from another controller."
        setDeadline(.seconds(90), message: "Shot observation timed out.")
    }

    private func saveCaptureIfReady() {
        guard externalCleaning?.active != true, capture.phase == .complete, pendingCommand == nil else { return }
        if duration == nil {
            if !waitingForDuration, let peripheral, let field = remoteFields[0xFF13] {
                waitingForDuration = true
                setRemoteTimeout()
                peripheral.readValue(for: field)
            }
            return
        }
        guard ownsRunningShot, !commandInhibited, let startedAt, let targetGrams, let duration else {
            disconnect(captureOrigin == .external ? "External shot observed." : "Ownership unconfirmed. This capture was not saved.")
            return
        }
        pendingStorage = OwnedStopperShot.make(start: startedAt, duration: duration, target: targetGrams,
                                                beanID: beanID, manual: manualStop, boiler: boiler, machineID: machineID,
                                                capture: capture, origin: captureOrigin)
        savePendingCapture()
        disconnect("Capture finished.", failure: false)
    }

    private var remoteCandidates: [UUID: CBPeripheral] = [:]
    private var remoteScanWindow: Task<Void, Never>?

    private func pickRemoteCandidate() {
        guard let central, peripheral == nil else { return }
        guard remoteCandidates.count == 1, let candidate = remoteCandidates.values.first else {
            let missing = remoteCandidates.isEmpty
            disconnect(missing ? "No ShotStopper found." : "More than one ShotStopper is nearby. Connect with only your machine in range.")
            return
        }
        beginConnection(candidate, central: central)
    }

    private func beginConnection(_ peripheral: CBPeripheral, central: CBCentralManager) {
        central.stopScan()
        remoteCandidates.removeAll()
        self.peripheral = peripheral
        connection = "Connecting to ShotStopper…"
        central.connect(peripheral)
    }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var status: CBCharacteristic?
    private var yield: CBCharacteristic?
    private var notifications: Set<UInt16> = []
    private var baseline = Baseline.none
    private var lastStatus: StopperStatus?
    private var deadline: Task<Void, Never>?

    #if os(watchOS)
    private let log = Logger(subsystem: "app.pull.native", category: "WatchShotStopper")
    private var lastCallback: ContinuousClock.Instant?
    private var longestCallbackGap = Duration.zero
    private var largestGap = 0
    private var gapAfterSequence: UInt16 = 0
    private var gapShotTime: UInt16 = 0
    private var gapShotSpan: UInt16 = 0
    private var gapCallbackSpan = Duration.zero
    private var bluetoothErrors = 0
    private var loggedErrors: Set<String> = []

    func sceneChanged(_ phase: String, background: Bool) {
        guard observing else { return }
        log.notice("Scene \(phase, privacy: .public); capture \(String(describing: self.capture.phase), privacy: .public); samples \(self.capture.samples.count)")
        if background && controlExecution {
            log.notice("Keeping in-flight subscription in background")
        }
    }

    func luminanceChanged(_ reduced: Bool) {
        paddleReduced = reduced
        if reduced { paddleShot.clear() }
        guard observing else { return }
        log.notice("Reduced luminance \(reduced); samples \(self.capture.samples.count)")
    }

    private func recordBluetoothError(_ event: String, characteristic: CBCharacteristic? = nil, error: Error?) {
        bluetoothErrors += 1
        let stream = characteristic.flatMap { value in Self.required.first { Self.matches(value.uuid, $0) } }
        let label = stream.map { event + " " + String($0, radix: 16, uppercase: true) } ?? event
        guard loggedErrors.insert(label).inserted else { return }
        let failure = error as NSError?
        log.error("Bluetooth \(label, privacy: .public); domain \(failure?.domain ?? "none", privacy: .public); code \(failure?.code ?? 0)")
    }

    private func recordAcceptedSample(after previous: StopperSample?) {
        let now = ContinuousClock.now
        defer { lastCallback = now }
        guard let previous, let sample = capture.samples.last, let lastCallback else { return }
        let callbackSpan = lastCallback.duration(to: now)
        longestCallbackGap = max(longestCallbackGap, callbackSpan)
        let missing = Int(sample.sequence &- previous.sequence) - 1
        if missing > largestGap {
            largestGap = missing
            gapAfterSequence = previous.sequence
            gapShotTime = previous.timeDeciseconds
            gapShotSpan = sample.timeDeciseconds - previous.timeDeciseconds
            gapCallbackSpan = callbackSpan
        }
    }

    private func logCaptureEnd(_ message: String) {
        let leading = capture.samples.first.map { Int($0.sequence) } ?? 0
        let last = capture.samples.last.map { Int($0.sequence) } ?? -1
        log.notice("Closing observation: \(message, privacy: .public); phase \(String(describing: self.capture.phase), privacy: .public); received \(self.capture.samples.count); first offset \(leading); last sequence \(last); missing between samples \(self.capture.missingSamples); Bluetooth errors \(self.bluetoothErrors)")
        log.notice("Largest gap \(self.largestGap) after sequence \(self.gapAfterSequence) at shot time \(self.gapShotTime) ds; shot span \(self.gapShotSpan) ds; callback span \(self.gapCallbackSpan / .milliseconds(1)) ms; longest callback interval \(self.longestCallbackGap / .milliseconds(1)) ms")
    }
    #endif

    private enum Baseline { case none, readingYield, readingStatus, done }

    private func connect() {
        guard !observing else { return }
        guard PullBluetoothVisit.acquire(self) else {
            connectionFailed = true
            connection = "Another Bluetooth session is active in Pull."
            return
        }
        externalCleaning = nil
        runIsIdle = false
        runCounter = nil
        attemptedPreferredGoal = false
        captureOrigin = .none
        finishedShotID = nil
        remoteReady = false
        targetGrams = nil
        scaleReady = nil
        manualMode = nil
        commandInhibited = false
        manualStop = false
        duration = nil
        startedAt = nil
        stoppedShotAt = nil
        issuedAt = nil
        observing = true
        connection = "Checking Bluetooth…"
        capture = StopperCapture()
        baseline = .none
        lastStatus = nil
        #if os(watchOS)
        lastCallback = nil
        longestCallbackGap = .zero
        largestGap = 0
        gapAfterSequence = 0
        gapShotTime = 0
        gapShotSpan = 0
        gapCallbackSpan = .zero
        bluetoothErrors = 0
        loggedErrors.removeAll()
        log.notice("Starting ShotStopper observation")
        #endif
        central = CBCentralManager(delegate: self, queue: .main)
        setDeadline(.seconds(25), message: "ShotStopper did not become ready. Try connecting again.")
    }

    private func setDeadline(_ delay: Duration, message: String) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.disconnect(message)
        }
    }

    func disconnect(_ message: String = "Disconnected", failure: Bool = true) {
        scaleConnected = nil
        cancelTankInspection()
        connectionFailed = failure
        paddleShot.clear()
        observedRemoteShot = false
        requestedObservedTarget = false
        observedTarget = nil
        #if os(iOS)
        liveActivity.end()
        #endif
        let pendingOutcome = pendingCommand != nil
        if ownedCleaning != nil || (pendingOutcome && startingCleaning != nil) { endCleaning(.unconfirmed) }
        careContext = nil
        #if os(watchOS)
        if observing { logCaptureEnd(message) }
        #endif
        deadline?.cancel()
        deadline = nil
        remoteTimeout?.cancel()
        remoteTimeout = nil
        remoteScanWindow?.cancel()
        remoteScanWindow = nil
        remoteCandidates.removeAll()
        remoteFields.removeAll()
        readQueue.removeAll()
        deferredDrive = nil
        applyingTarget = false
        verifyingTarget = false
        pendingCommand = nil
        queuedCleaningAnswer = nil
        manualWrite = nil
        preflight = nil
        permitCommand = nil
        waitingForDuration = false
        remoteReady = false
        ownsRunningShot = false
        ownedCounter = nil
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.stopScan()
        central?.delegate = nil
        central = nil
        peripheral = nil
        status = nil
        yield = nil
        notifications.removeAll()
        observing = false
        PullBluetoothVisit.release(self)
        externalCleaning?.connectionLost()
        runIsIdle = false
        connection = pendingOutcome ? "Connection lost before confirmation. Check the machine. Pull will not retry." : message
        if pendingOutcome { commandFeedback = connection }
        capture.interrupt()
    }

    private static let service: UInt16 = 0x0FFE
    private static let statusID: UInt16 = 0xFF12
    private static let yieldID: UInt16 = 0xFF14
    private static let sampleID: UInt16 = 0xFF1A
    private static let required = Set([statusID, yieldID, sampleID])

    private static func uuids(_ short: UInt16) -> [CBUUID] {
        let hex = String(format: "%04X", short)
        return [CBUUID(string: hex),
                CBUUID(string: "0000\(hex)-0000-1000-8000-00805F9B34FB"),
                CBUUID(string: "00000000-0000-0000-0000-00000000\(hex)")]
    }

    private static func matches(_ uuid: CBUUID, _ short: UInt16) -> Bool {
        uuids(short).contains(uuid)
    }
}

extension ShotStopperObserver: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        switch central.state {
        case .poweredOn:
            guard peripheral == nil, !central.isScanning else { return }
            connection = "Scanning for ShotStopper"
            // An unfiltered foreground scan also permits exact-name discovery.
            central.scanForPeripherals(withServices: nil)
            remoteScanWindow = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                self?.pickRemoteCandidate()
            }
        case .resetting:
            #if os(watchOS)
            if peripheral != nil { disconnect("Bluetooth reset.") }
            #endif
        case .unknown:
            break
        case .poweredOff:
            disconnect("Bluetooth is off.")
        case .unauthorized:
            disconnect("Allow Bluetooth access for Pull in Settings.")
        case .unsupported:
            disconnect("Bluetooth LE is unavailable on this device.")
        @unknown default:
            disconnect("Bluetooth is unavailable.")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.central === central, self.peripheral == nil else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        // A Bookoo scale advertises the same service: with the machine off
        // it is free and nearby, and must not be taken for a ShotStopper.
        guard !ScaleDrivers.isScale(name: name),
              name == "shotStopper" || services.contains(where: { Self.matches($0, Self.service) }) else { return }
        remoteCandidates[peripheral.identifier] = peripheral
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central, self.peripheral === peripheral else { return }
        peripheral.delegate = self
        peripheral.discoverServices(Self.uuids(Self.service))
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, self.peripheral === peripheral else { return }
        #if os(watchOS)
        recordBluetoothError("connection failed", error: error)
        #endif
        disconnect("Could not connect to ShotStopper.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.central === central, self.peripheral === peripheral else { return }
        #if os(watchOS)
        recordBluetoothError("peripheral disconnected", error: error)
        #endif
        disconnect("ShotStopper disconnected.")
    }
}

extension ShotStopperObserver: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { Self.matches($0.uuid, Self.service) }) else {
            disconnect("ShotStopper service was not found.")
            return
        }
        let additional: [UInt16] = [0xFF11, 0xFF13, 0xFF15, 0xFF16, 0xFF17, 0xFF18]
        peripheral.discoverCharacteristics((Self.required.sorted() + additional).flatMap(Self.uuids), for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let characteristics = service.characteristics else {
            disconnect("Could not read the ShotStopper service.")
            return
        }
        func characteristic(_ id: UInt16) -> CBCharacteristic? {
            characteristics.first { Self.matches($0.uuid, id) }
        }
        guard let status = characteristic(Self.statusID), let yield = characteristic(Self.yieldID),
              status.properties.contains(.read), yield.properties.contains(.read) else {
            disconnect("ShotStopper status or yield is unavailable.")
            return
        }
        guard let sample = characteristic(Self.sampleID) else {
            disconnect("This firmware does not expose FF1A curve samples.")
            return
        }
        var streams = [status, yield, sample]
        for id: UInt16 in [0xFF11, 0xFF13, 0xFF15, 0xFF16, 0xFF17, 0xFF18] {
            guard let field = characteristic(id), field.properties.contains(id == 0xFF17 ? .write : .read) else {
                disconnect("This firmware does not expose the required remote shot controls.")
                return
            }
            remoteFields[id] = field
            if id == 0xFF18 || (id == 0xFF16 && field.properties.contains(.notify)) { streams.append(field) }
        }
        guard streams.allSatisfy({ $0.properties.contains(.notify) }) else {
            disconnect("ShotStopper does not support the required notifications.")
            return
        }
        self.status = status
        self.yield = yield
        connection = "Subscribing to shot data…"
        for stream in streams {
            peripheral.setNotifyValue(true, for: stream)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if characteristic === remoteFields[0xFF16] { return }
        let required = Self.required.union([0xFF18])
        guard error == nil, characteristic.isNotifying,
              let id = required.first(where: { Self.matches(characteristic.uuid, $0) }) else {
            #if os(watchOS)
            recordBluetoothError("notification state", characteristic: characteristic, error: error)
            #endif
            disconnect("Could not subscribe to shot data.")
            return
        }
        notifications.insert(id)
        if notifications == required, baseline == .none, let yield {
            baseline = .readingYield
            peripheral.readValue(for: yield)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if characteristic === remoteFields[0xFF16], manualWrite == .writing {
            guard error == nil else {
                manualMode = nil
                failPreflight("ShotStopper did not accept the manual mode write.")
                return
            }
            manualWrite = .readingBack
            setRemoteTimeout()
            peripheral.readValue(for: characteristic)
            return
        }
        if characteristic === remoteFields[0xFF11], preflight == .start, applyingTarget {
            applyingTarget = false
            guard error == nil else {
                failPreflight("ShotStopper refused the bean target."); return
            }
            verifyingTarget = true
            remoteTimeout?.cancel()
            // The firmware consumes the GATT setpoint on its scale loop.
            // Give that loop time before checking the goal and readiness again.
            remoteTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self, self.preflight == .start, self.controlVisible, self.controlActive,
                      self.runIsIdle, self.runCounter == self.preflightCounter else {
                    self?.failPreflight("Machine state changed while setting the target.")
                    return
                }
                self.readQueue = [0xFF15, 0xFF16, 0xFF12, 0xFF11, 0xFF18]
                self.setRemoteTimeout()
                self.readNextRemoteField()
            }
            return
        }
        guard characteristic === remoteFields[0xFF17], let pending = pendingCommand else { return }
        if error != nil {
            loseCommandCertainty()
        } else if pending.command.isCleaning {
            cleaningWriteConfirmed = true
            if let packet = queuedCleaningAnswer {
                queuedCleaningAnswer = nil
                consumeRemoteValue(0xFF18, packet: packet)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if baseline == .done, let id = remoteFields.first(where: { $0.value === characteristic })?.key {
            consumeRemoteValue(id, packet: error == nil ? characteristic.value : nil)
            return
        }
        #if os(watchOS)
        if error != nil || characteristic.value == nil {
            recordBluetoothError("value update", characteristic: characteristic, error: error)
        }
        #endif
        if baseline == .readingYield, characteristic === yield, let status {
            baseline = .readingStatus
            peripheral.readValue(for: status)
            return
        }
        if baseline == .readingStatus, characteristic === status {
            guard error == nil, let packet = characteristic.value, let initial = StopperStatus(packet) else {
                disconnect("Could not read a valid ShotStopper status.")
                return
            }
            baseline = .done
            deadline?.cancel()
            deadline = nil
            connection = "Observing ShotStopper"
            lastStatus = initial
            capture.receive(initial)
            if initial == .brewing, paddleEligible {
                paddleShot.begin(at: .now, joined: true, manual: nil)
                if let manual = remoteFields[0xFF16] { peripheral.readValue(for: manual) }
            }
            if let run = remoteFields[0xFF18], run.isNotifying { peripheral.readValue(for: run) }
            if initial == .brewing || initial == .latched || initial == .stopped {
                capture.joinInProgress(waitingForYield: initial == .stopped)
                captureOrigin = .external
                connection = "Watching a shot already in progress."
            } else {
                connection = capture.phase == .ready ? "Reading ShotStopper…" : "ShotStopper is busy."
            }
            #if os(watchOS)
            log.notice("Subscriptions confirmed; baseline FF12 \(initial.rawValue)")
            #endif
            if capture.isCapturing {
                setDeadline(.seconds(initial == .stopped ? 12 : 90), message: "Shot observation timed out.")
            } else {
                setDeadline(.seconds(5), message: "ShotStopper did not report its run state.")
            }
            return
        }
        guard baseline == .done, externalCleaning?.active != true else { return }
        if characteristic === status, readQueue.first == 0xFF12 {
            consumeRemoteValue(0xFF12, packet: error == nil ? characteristic.value : nil)
        }
        guard error == nil, let packet = characteristic.value else {
            if characteristic === status { paddleShot.clear() }
            if characteristic === yield, capture.phase == .waitingForYield {
                connection = "Could not read final yield. Waiting for a notification."
            }
            return
        }
        if characteristic === status {
            guard let update = StopperStatus(packet) else { paddleShot.clear(); return }
            guard update != lastStatus else { return }
            lastStatus = update
            if paddleEligible {
                switch update {
                case .brewing where capture.phase == .ready:
                    requestedObservedTarget = false
                    observedTarget = nil
                    paddleShot.begin(at: .now, joined: false, manual: nil)
                    // Read at the shot edge. A cached idle value may be arbitrarily
                    // old, and an independent controller may have armed FF16.
                    if let manual = remoteFields[0xFF16], readQueue.first != 0xFF16 {
                        peripheral.readValue(for: manual)
                    }
                case .latched:
                    paddleShot.latch(at: .now)
                    readObservedTargetIfLatched()
                case .idle, .stopped, .completed:
                    paddleShot.clear()
                case .brewing:
                    break
                }
            } else {
                paddleShot.clear()
            }
            if update != .idle && update != .completed { cancelTankInspection() }
            let previousPhase = capture.phase
            #if os(watchOS)
            log.notice("FF12 \(update.rawValue); samples \(self.capture.samples.count)")
            #endif
            capture.receive(update)
            if capture.phase != previousPhase {
                switch capture.phase {
                case .brewing:
                    remoteReady = false
                    if !ownsRunningShot && captureOrigin == .none { captureOrigin = .external }
                    if captureOrigin == .external && pendingCommand == nil {
                        connection = "Watching a shot from another controller."
                    }
                    setDeadline(.seconds(90), message: "Shot observation timed out.")
                case .waitingForYield:
                    stoppedShotAt = .now
                    #if os(iOS)
                    liveActivity.end()
                    #endif
                    setDeadline(.seconds(12), message: "Final yield timed out.")
                default:
                    break
                }
            }
            if capture.phase == .complete {
                saveCaptureIfReady()
            } else if capture.phase == .waitingForYield {
                if update == .completed, let yield {
                    peripheral.readValue(for: yield)
                }
            }
        } else if characteristic === yield {
            if let value = StopperYield(packet) {
                #if os(watchOS)
                if capture.isCapturing { log.notice("FF14 received; samples \(self.capture.samples.count)") }
                #endif
                capture.receive(value)
                if capture.phase == .complete {
                    saveCaptureIfReady()
                }
            }
        } else if Self.matches(characteristic.uuid, Self.sampleID), let sample = StopperSample(packet) {
            #if os(watchOS)
            let previous = capture.samples.last
            #endif
            let count = capture.samples.count
            capture.receive(sample)
            guard capture.samples.count > count else { return }
            if paddleEligible, capture.phase == .brewing {
                paddleShot.sample(sample, at: .now)
                readObservedTargetIfLatched()
            }
            #if os(watchOS)
            recordAcceptedSample(after: previous)
            #elseif os(iOS)
            if capture.phase == .brewing, captureOrigin == .local { liveActivity.sample(sample) }
            #endif
        }
    }
}

