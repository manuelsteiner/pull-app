import Foundation

struct StopperRunState {
    enum Command: Equatable {
        case start, stop, clean(ExternalCleaningObservation.Program), stopCleaning, manual(Bool)
        var packet: Data {
            switch self {
            case .manual(let armed): Data([armed ? 1 : 0])
            case .start: Data([1, 0, 0, 0])
            case .stop, .stopCleaning: Data([2, 0, 0, 0])
            case .clean(let program):
                Data([program.rawValue, program.onSeconds, program.offSeconds, program == .timedFlush ? 0 : program.count])
            }
        }
        var startsRun: Bool { self != .stop && self != .stopCleaning }
        var isCleaning: Bool {
            switch self {
            case .clean, .stopCleaning: true
            case .start, .stop, .manual: false
            }
        }
    }

    let source: UInt8
    let kind: UInt8
    let phase: UInt8
    let cycle: UInt8
    let cycles: UInt8
    let refusal: UInt8
    let counter: UInt8

    init?(_ packet: Data) {
        let bytes = Array(packet)
        guard bytes.count == 7, bytes[0] <= 2, bytes[2] <= 2 else { return nil }
        source = bytes[0]
        kind = bytes[1]
        phase = bytes[2]
        cycle = bytes[3]
        cycles = bytes[4]
        refusal = bytes[5]
        counter = bytes[6]
    }

    var idle: Bool { source == 0 && kind == 0 && phase == 0 }
    var remoteShot: Bool { source == 2 && kind == 1 && phase == 1 }

    enum Answer: Equatable { case waiting, accepted, refused(UInt8), ambiguous }

    // FF18 is shared by all connected clients. Only one controller can issue
    // commands at a time for the next counter to acknowledge this write.
    func answer(to command: Command, after baseline: UInt8) -> Answer {
        if counter == baseline { return .waiting }
        guard counter == baseline &+ 1 else { return .ambiguous }
        if refusal != 0 { return .refused(refusal) }
        switch command {
        case .manual: return .ambiguous
        case .start: return remoteShot ? .accepted : .ambiguous
        case .stop, .stopCleaning: return idle ? .accepted : .ambiguous
        case .clean(let program):
            return source == 2 && kind == program.rawValue && phase == 1 && cycle == 1 && cycles == program.count
                ? .accepted : .ambiguous
        }
    }

    static func word(_ packet: Data?) -> Int? {
        guard let packet, packet.count == 2 else { return nil }
        let bytes = Array(packet)
        return Int(StopperSample.word(bytes[0], bytes[1]))
    }
}

struct ExternalCleaningObservation: Equatable {
    enum Program: UInt8, CaseIterable, Identifiable {
        case timedFlush = 3, detergent = 4, water = 5

        var id: UInt8 { rawValue }
        var onSeconds: UInt8 { self == .timedFlush ? 2 : 10 }
        var offSeconds: UInt8 { self == .timedFlush ? 0 : 10 }
        var count: UInt8 { self == .timedFlush ? 1 : (self == .water ? 5 : 8) }
        var careKind: String {
            switch self {
            case .timedFlush: "flush"
            case .water: "backflush"
            case .detergent: "detergent"
            }
        }

        var preparation: String {
            switch self {
            case .timedFlush: "Remove the portafilter. Keep clear of the group."
            case .water: "Lock in the blind basket, clean, without detergent."
            case .detergent: "Lock in the blind basket with a quarter teaspoon of detergent."
            }
        }

        var title: String {
            switch self {
            case .timedFlush: "Timed flush"
            case .detergent: "Detergent backflush"
            case .water: "Water backflush"
            }
        }
    }

    enum Phase { case waterOn, pause, ended, disconnected }

    let program: Program
    private(set) var phase: Phase
    private(set) var cycle: UInt8
    private(set) var cycles: UInt8

    var active: Bool { phase == .waterOn || phase == .pause }
    var cycleLabel: String? { active && cycle > 0 && cycle <= cycles && cycles > 1 ? "Cycle \(cycle) of \(cycles)" : nil }

    static func update(_ previous: Self?, with run: StopperRunState) -> Self? {
        if run.source == 2, let program = Program(rawValue: run.kind), run.phase == 1 || run.phase == 2 {
            return Self(program: program, phase: run.phase == 1 ? .waterOn : .pause, cycle: run.cycle, cycles: run.cycles)
        }
        guard run.idle, var previous else { return nil }
        previous.phase = .ended
        return previous
    }

    mutating func connectionLost() {
        if active { phase = .disconnected }
    }
}

struct OwnedCleaningRun {
    let program: ExternalCleaningObservation.Program
    let counter: UInt8
    private(set) var progress: ExternalCleaningObservation
    enum Outcome: Equatable { case running, completed, unconfirmed }

    init?(program: ExternalCleaningObservation.Program, after baseline: UInt8, accepted run: StopperRunState) {
        guard run.answer(to: .clean(program), after: baseline) == .accepted,
              let progress = ExternalCleaningObservation.update(nil, with: run) else { return nil }
        self.program = program
        counter = run.counter
        self.progress = progress
    }

    mutating func receive(_ state: StopperRunState) -> Outcome {
        guard state.counter == counter, state.refusal == 0 else { return .unconfirmed }
        if state.idle {
            return state.cycle == 0 && state.cycles == 0 &&
                progress.cycle == program.count && progress.phase == .waterOn ? .completed : .unconfirmed
        }
        guard let next = ExternalCleaningObservation.update(nil, with: state), next.program == program,
              next.cycles == program.count, next.cycle <= program.count,
              next.phase != .pause || next.cycle < program.count,
              advancesOrRepeats(next) else {
            return .unconfirmed
        }
        progress = next
        return .running
    }

    private func advancesOrRepeats(_ next: ExternalCleaningObservation) -> Bool {
        if next.cycle == progress.cycle {
            return next.phase == progress.phase || (progress.phase == .waterOn && next.phase == .pause)
        }
        // It is safe to miss intermediate notifications. Completion still
        // requires a report of water on in the last cycle.
        return next.cycle > progress.cycle
    }

    func canStop(_ run: StopperRunState) -> Bool {
        run.counter == counter && run.refusal == 0 && run.source == 2 && run.kind == program.rawValue &&
            run.cycles == program.count && (run.phase == 1 || run.phase == 2)
    }
}

struct OwnedCareRun: Codable {
    let id: String
    let machineID: String
    let kind: String
    let at: Int
    let cycles: Int
    let durationS: Int
}

enum StopperCaptureOrigin {
    case none, external, local, unconfirmed
}

struct OwnedStopperShot: Codable, Identifiable {
    let id: String
    let startedAt: Int
    let durationDs: Int
    let yieldDg: Int?
    let targetG: Int?
    let beanId: String?
    let ended: String
    let samples: [[Int]]?
    let samplesTotal: Int?
    /// The Micra's coffee boiler when the shot started (`boiler` in the API).
    var boiler: Boiler?
    /// The machine this device drove (`machine_id`); left out when the app
    /// doesn't know it, so the hub picks.
    var machineId: String? = nil
    let source = "phone"

    /// °C, as Pull Web stores it; either part may be missing (the cloud
    /// reports only the target).
    struct Boiler: Codable, Equatable {
        let current: Double?
        let target: Double?
    }

    private enum CodingKeys: String, CodingKey {
        case id, startedAt, durationDs, yieldDg, targetG, beanId, ended, samples, samplesTotal, boiler, machineId
    }

    static func make(start: Date, duration: Int, target: Int, beanID: String?, manual: Bool, boiler: Boiler? = nil,
                     machineID: String? = nil, capture: StopperCapture, origin: StopperCaptureOrigin) -> Self? {
        guard origin == .local, capture.phase == .complete, duration > 0 else { return nil }
        let id = String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(15))
        let points = capture.samples.map { [Int($0.timeDeciseconds), Int($0.weightDecigrams)] }
        let measured: Int?
        if case .measured(let weight) = capture.finalYield { measured = Int(weight) } else { measured = nil }
        return Self(id: id, startedAt: Int(start.timeIntervalSince1970), durationDs: duration,
                    yieldDg: measured, targetG: target,
                    beanId: beanID, ended: manual ? "manual" : "auto",
                    samples: points.count >= 2 ? points : nil,
                    samplesTotal: points.count >= 2 ? capture.samplesTotal : nil,
                    boiler: boiler, machineId: machineID)
    }
}
