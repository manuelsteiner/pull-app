import Foundation

// What Brew mode needs from a scale, one driver per protocol. Only the
// Bookoo Themis (Mini and Ultra) for now; Acaia and others can follow as
// more drivers. Foundation only, so `scripts/` can test the packets.

/// One weight notification.
struct ScaleReading: Equatable, Sendable {
    /// Net weight on the scale, g.
    let grams: Double
    /// The scale's own timer, ms; nil when the protocol doesn't send it.
    let timerMs: Int?
    /// Battery, percent.
    let battery: Int?
}

enum ScaleCommand: CaseIterable, Sendable {
    case tare, startTimer, stopTimer, resetTimer, tareAndStart
}

protocol ScaleDriver: Sendable {
    /// "Bookoo".
    var brand: String { get }
    /// The GATT service and its characteristics (16-bit UUIDs).
    var service: UInt16 { get }
    var notify: UInt16 { get }
    var write: UInt16 { get }
    /// Characteristics this scale never has: a peripheral with any of them
    /// is something else (the ShotStopper shares the Bookoo's service).
    var foreign: Set<UInt16> { get }
    /// 0.1 s between readings.
    var intervalDs: Int { get }
    /// Whether an advertised name is this scale.
    func matches(name: String?) -> Bool
    /// "Themis Mini" from the advertised name.
    func model(name: String?) -> String
    func parse(_ packet: Data) -> ScaleReading?
    func packet(_ command: ScaleCommand) -> Data?
}

/// Bookoo Themis Mini and Ultra: service 0x0FFE, weight on FF11 (20 bytes,
/// 10 Hz), commands on FF12. Packets after the ShotStopper fork's tables
/// (`AcaiaArduinoBLE.cpp`, the `GENERIC` scale and `TARE_START_TIMER_BOOKOO`).
struct BookooDriver: ScaleDriver {
    let brand = "Bookoo"
    let service: UInt16 = 0x0FFE
    let notify: UInt16 = 0xFF11
    let write: UInt16 = 0xFF12
    /// The ShotStopper's own characteristics on 0x0FFE.
    let foreign: Set<UInt16> = [0xFF13, 0xFF14, 0xFF17, 0xFF18, 0xFF1A]
    let intervalDs = 1

    /// The ShotStopper advertises "shotStopper"; the scales "BOOKOO_…".
    func matches(name: String?) -> Bool {
        guard let name else { return false }
        return name.uppercased().hasPrefix("BOOKOO")
    }

    func model(name: String?) -> String {
        let upper = name?.uppercased() ?? ""
        if upper.contains("ULTRA") { return "Themis Ultra" }
        if upper.contains("MINI") { return "Themis Mini" }
        return "Bookoo Themis"
    }

    /// 20 bytes: 0 product (0x03), 1 type, 2–4 timer ms (big endian),
    /// 5 unit, 6 sign ('+' or '-'), 7–9 weight in 0.01 g (big endian),
    /// 10 flow sign, 11–12 flow in 0.01 g/s, 13 battery %, …, 19 checksum.
    func parse(_ packet: Data) -> ScaleReading? {
        let b = Array(packet)
        guard b.count == 20, b[0] == 0x03, b[6] == 0x2B || b[6] == 0x2D else { return nil }
        let ms = Int(b[2]) << 16 | Int(b[3]) << 8 | Int(b[4])
        let hundredths = Int(b[7]) << 16 | Int(b[8]) << 8 | Int(b[9])
        let grams = Double(hundredths) / 100 * (b[6] == 0x2D ? -1 : 1)
        let battery = b[13] <= 100 ? Int(b[13]) : nil
        return ScaleReading(grams: grams, timerMs: ms, battery: battery)
    }

    func packet(_ command: ScaleCommand) -> Data? {
        let bytes: [UInt8] = switch command {
        case .tare: [0x03, 0x0A, 0x01, 0x00, 0x00, 0x08]
        case .startTimer: [0x03, 0x0A, 0x04, 0x00, 0x00, 0x0A]
        case .stopTimer: [0x03, 0x0A, 0x05, 0x00, 0x00, 0x0D]
        case .resetTimer: [0x03, 0x0A, 0x06, 0x00, 0x00, 0x0C]
        case .tareAndStart: [0x03, 0x0A, 0x07, 0x00, 0x00, 0x00]
        }
        return Data(bytes)
    }
}

/// Every driver the app knows, tried in order.
enum ScaleDrivers {
    static let all: [any ScaleDriver] = [BookooDriver()]

    static func driver(for name: String?) -> (any ScaleDriver)? {
        // Never a ShotStopper: it shares the Bookoo's service.
        guard name?.lowercased() != "shotstopper" else { return nil }
        return all.first { $0.matches(name: name) }
    }

    /// Whether an advertised name is a scale (the ShotStopper scan skips these).
    static func isScale(name: String?) -> Bool { driver(for: name) != nil }
}

/// Whether the scale's own timer is running, from its readings: the
/// Bookoo sends its timer in every packet, but no button event. Running
/// when the timer moved; stopped when it held still for half a second.
struct ScaleTimerWatch: Equatable, Sendable {
    enum Change: Equatable {
        case started(atMs: Int)
        /// Stopped at `atMs` on the scale's display; `since` is the first
        /// reading that held still (or the reset), when it really stopped.
        case stopped(atMs: Int, since: Date)
    }

    private(set) var running: Bool?
    private var lastMs: Int?
    private var stillSince: Date?

    mutating func feed(_ ms: Int?, at date: Date) -> Change? {
        guard let ms else { return nil }
        defer { lastMs = ms }
        guard let lastMs else { return nil }
        if ms > lastMs {
            stillSince = nil
            if running != true {
                running = true
                return .started(atMs: ms)
            }
        } else if ms == lastMs {
            if stillSince == nil { stillSince = date }
            if running == true, let since = stillSince, date.timeIntervalSince(since) >= 0.5, ms > 0 {
                running = false
                return .stopped(atMs: ms, since: since)
            }
            if running == nil, let since = stillSince, date.timeIntervalSince(since) >= 0.5 { running = false }
        } else {
            // Reset to zero (or a lower value): stopped and cleared.
            stillSince = date
            if running == true {
                running = false
                return .stopped(atMs: lastMs, since: date)
            }
            running = false
        }
        return nil
    }
}
