import Foundation

/// Correlates the FF12 shot lifecycle with the FF18 paddle source. It never
/// grants command or save ownership.
struct PaddleShotPresentation {
    typealias Instant = ContinuousClock.Instant

    enum Hint: Equatable {
        case keep(warm: Bool)
        case handoff(warm: Bool, latchedAt: Instant)
    }

    private struct Run {
        let kind: UInt8
        let counter: UInt8
        let at: Instant
    }

    private struct Shot {
        let started: Instant
        let joined: Bool
        var controlled: Bool?
        var counter: UInt8?
        var warm: Bool?
        var sampleAt: Instant?
        var latchStatusAt: Instant?
        var latchRunAt: Instant?
        var latchedAt: Instant?
    }

    private var run: Run?
    private var shot: Shot?

    mutating func begin(at now: Instant, joined: Bool, manual: Bool?) {
        guard shot == nil else { return }
        shot = Shot(started: now, joined: joined, controlled: manual.map { !$0 })
        if let run, run.kind == 0, run.at.duration(to: now) <= .milliseconds(750) {
            shot?.counter = run.counter
        }
    }

    mutating func manualReadback(_ armed: Bool?, at now: Instant) {
        guard var current = shot, let armed else { return }
        if armed {
            current.controlled = false
        } else if !current.joined, current.controlled == nil,
                  current.latchStatusAt == nil, current.latchRunAt == nil,
                  current.started.duration(to: now) <= .milliseconds(750) {
            current.controlled = true
        }
        shot = current
    }

    mutating func receive(_ state: StopperRunState?, at now: Instant, eligible: Bool) {
        guard let state, eligible else { clear(); return }
        if state.idle {
            run = nil
            if shot?.counter != nil { shot = nil }
            return
        }
        guard state.source == 1, state.phase == 1, state.kind <= 1,
              state.cycle == 0, state.cycles == 0 else { clear(); return }
        run = Run(kind: state.kind, counter: state.counter, at: now)
        guard var current = shot else { return }
        if let counter = current.counter, state.counter != counter {
            clear()
            return
        }
        if state.kind == 0 {
            guard current.latchRunAt == nil else { clear(); return }
            current.counter = state.counter
        } else if current.counter != nil, current.latchRunAt == nil {
            current.latchRunAt = now
        }
        shot = current
        confirmLatch()
    }

    mutating func sample(_ sample: StopperSample, at now: Instant) {
        guard var current = shot else { return }
        current.sampleAt = now
        if current.warm == nil, current.counter != nil, current.controlled == true,
           current.latchStatusAt == nil, current.latchRunAt == nil, sample.timeDeciseconds < 30 {
            current.warm = !current.joined && sample.timeDeciseconds <= 12 &&
                current.started.duration(to: now) <= .milliseconds(1200)
        }
        shot = current
        confirmLatch()
    }

    mutating func latch(at now: Instant) {
        guard shot?.latchStatusAt == nil else { return }
        shot?.latchStatusAt = now
        confirmLatch()
    }

    var isKnownManual: Bool { shot?.controlled == false && shot?.counter != nil }
    var hasConfirmedLatch: Bool { shot?.latchedAt != nil && shot?.controlled == true }

    mutating func clear() {
        run = nil
        shot = nil
    }

    private mutating func confirmLatch() {
        guard var current = shot, current.latchedAt == nil, current.controlled != false,
              let status = current.latchStatusAt, let run = current.latchRunAt,
              min(status, run).duration(to: max(status, run)) <= .milliseconds(750),
              let sample = current.sampleAt,
              min(sample, status, run).duration(to: max(sample, status, run)) <= .milliseconds(750) else { return }
        // The firmware cannot publish a real latch for an FF16 manual shot.
        // On late evidence use the compact clock, never replay the warm entry.
        if current.warm == nil { current.warm = false }
        current.controlled = true
        current.latchedAt = min(status, run)
        shot = current
    }

    func hint(at now: Instant) -> Hint? {
        guard let shot, shot.controlled == true, let warm = shot.warm, let sample = shot.sampleAt,
              sample.duration(to: now) <= .milliseconds(750) else { return nil }
        if let latch = shot.latchedAt {
            return latch.duration(to: now) < .milliseconds(warm ? 2500 : 1500)
                ? .handoff(warm: warm, latchedAt: latch) : nil
        }
        guard shot.latchStatusAt == nil, shot.latchRunAt == nil,
              shot.started.duration(to: now) < .milliseconds(3500) else { return nil }
        return .keep(warm: warm)
    }
}
