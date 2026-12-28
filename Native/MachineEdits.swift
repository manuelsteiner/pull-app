import Foundation

/// The machine page's changes on their way to the machine, without the UI
/// (scripts/check-machines.swift tests it).
///
/// A number row (coffee target, standby minutes, pre-extraction times)
/// shows each tap at once and sends once, `delay` after the last tap. A tap
/// that brings the row back to what the machine confirmed cancels it. Any
/// other change (another row, a switch, a picker) first sends a number that
/// is still waiting, so changes go out one at a time, in the order they
/// were made, and none is dropped. Leaving the page sends at once (`flush`).
struct MachineEdits<Other> {
    static var delay: TimeInterval { 0.8 }

    enum Job {
        case number(key: String, value: Double)
        case other(Other)
    }

    struct Pending: Equatable {
        let key: String
        let value: Double
        let at: Date
    }

    /// The number row being tapped, not yet due.
    private(set) var pending: Pending?
    /// Due, in order, waiting for the one before to finish.
    private(set) var queue: [Job] = []
    /// On its way to the machine.
    private(set) var sending: Job?

    /// As the machine takes it: to 2 decimals.
    static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// A tap on a number row: `value` is the row's new value, `confirmed`
    /// what the machine last reported for it.
    mutating func tap(_ key: String, value: Double, confirmed: Double?, at: Date) {
        let value = Self.rounded(value)
        if let pending, pending.key != key { flush() }
        if let confirmed, Self.rounded(confirmed) == value {
            pending = nil
        } else {
            pending = Pending(key: key, value: value, at: at)
        }
    }

    /// A switch, picker or confirmed command: after whatever waits.
    mutating func add(_ other: Other) {
        flush()
        queue.append(.other(other))
    }

    /// Sends the waiting number now (leaving the page, the app going to
    /// the background, another change).
    mutating func flush() {
        guard let pending else { return }
        queue.append(.number(key: pending.key, value: pending.value))
        self.pending = nil
    }

    /// When the waiting number is due.
    var due: Date? { pending.map { $0.at.addingTimeInterval(Self.delay) } }

    mutating func ripen(at now: Date) {
        if let due, due <= now { flush() }
    }

    /// The next job to send, or nil if one is on its way or none is due.
    /// A number the machine already reports (a reading came in meanwhile,
    /// or the row went back) isn't sent.
    mutating func start(confirmed: (String) -> Double?) -> Job? {
        guard sending == nil else { return nil }
        while !queue.isEmpty {
            let job = queue.removeFirst()
            if case let .number(key, value) = job, let reported = confirmed(key), Self.rounded(reported) == value {
                continue
            }
            sending = job
            return job
        }
        return nil
    }

    /// The job on its way is done: on success the page shows what the
    /// machine reported, otherwise the row is back at the confirmed value.
    mutating func finished() { sending = nil }

    /// Drops what waits (the page lost its session).
    mutating func clear() {
        pending = nil
        queue = []
    }

    /// What a number row shows: the value being edited or sent, else the
    /// machine's report.
    func shown(_ key: String, confirmed: Double) -> Double {
        if let pending, pending.key == key { return pending.value }
        // The newest first: queued jobs came after the one on its way.
        for job in queue.reversed() + [sending].compactMap({ $0 }) {
            if case let .number(k, value) = job, k == key { return value }
        }
        return confirmed
    }

    /// Whether a number row's value is on its way (queued or sending).
    func isSending(_ key: String) -> Bool {
        for job in [sending].compactMap({ $0 }) + queue {
            if case let .number(k, _) = job, k == key { return true }
        }
        return false
    }

    /// Whether anything waits or is on its way.
    var isIdle: Bool { pending == nil && queue.isEmpty && sending == nil }
}
