import Foundation

/// A brew running on the iPhone, as the watch mirrors it (time, weight,
/// step), the way the watch already follows a pull. The iPhone holds the
/// scale's one connection, so the watch can't read the scale itself; the
/// phone sends this over WatchConnectivity: a message while the watch app
/// is reachable, and the application context so a watch app opened later
/// still finds the brew.
struct BrewMirror: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case running, ended }

    var phase: Phase
    /// Wall-clock start: the watch counts the time itself.
    var startedAt: Date
    /// When the phone sent this.
    var sentAt: Date
    var weightDg: Int?
    var targetDg: Int?
    var doseDg: Int?
    /// The step due now and the next one with its time ("1:30 to 160 g").
    var step: String?
    var next: String?
    var bean: String?
    var scaleLost = false
    /// The phone's run had a scale (else the brew is a clock).
    var scale = true

    static let key = "pullBrewMirror"

    /// A running mirror the watch should still show: not ended, under an
    /// hour old, and heard from in the last five minutes.
    func live(at date: Date = .now) -> Bool {
        phase == .running && date.timeIntervalSince(startedAt) < 3600 && date.timeIntervalSince(sentAt) < 300
    }

    /// The weight is fresh enough to show as live (else it reads muted).
    func weightFresh(at date: Date = .now) -> Bool {
        date.timeIntervalSince(sentAt) < 10
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }

    static func decode(_ value: Any?) -> BrewMirror? {
        (value as? Data).flatMap { try? JSONDecoder().decode(BrewMirror.self, from: $0) }
    }
}
