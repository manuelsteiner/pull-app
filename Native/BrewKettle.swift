import Foundation
import Observation

/// One smart kettle, live, through pull-web: its status read every couple
/// of seconds while a screen shows it, a target sent a moment after the
/// last change, and Heat or Switch off on a tap. Brew mode's ready screen
/// (iPhone, iPad, watch) and a kettle's settings page each hold one.
///
/// Nothing here sends a command by itself: the target goes only when the
/// person picks a recipe or changes the temperature, heat and off only on
/// a tap. An unreachable server or kettle reads as offline, quietly.
@MainActor
@Observable
final class BrewKettle {
    /// The last reading of `kettleID`.
    private(set) var status: WebKettleStatus?
    private(set) var kettleID: String?
    /// A Heat or Switch off on its way.
    private(set) var switching = false
    /// Which: true for Heat, false for Switch off (nil: none yet).
    private(set) var switchingOn: Bool?
    /// A target on its way (sent, or waiting out the debounce).
    private(set) var settingTarget = false
    /// The server's refusal of the last command, for the settings page.
    private(set) var error: String?

    /// The last reading came in the last `lifetime`: a heating kettle
    /// blocks a brew's start only while its readings keep coming.
    private(set) var fresh = false
    static let lifetime: Duration = .seconds(10)

    /// The water last read on the base: the brew records it.
    private var measured: (id: String, celsius: Double, at: Date)?
    private var targetTask: Task<Void, Never>?
    /// The debounced target is past its wait and on its way to the server.
    private var targetSending = false
    private var expiry: Task<Void, Never>?

    /// The status for this kettle, nil before its first reading.
    func status(for id: String?) -> WebKettleStatus? {
        guard let id, id == kettleID else { return nil }
        return status
    }

    /// Still heating (`KettleText.heats`) by a current reading: the ready
    /// screen's start waits, as Pull's waits for the Micra.
    func heats(_ id: String?) -> Bool {
        fresh && KettleText.heats(status(for: id))
    }

    /// Reads the kettle now and then every `interval` until cancelled (the
    /// screen went away or the kettle changed). The server caches 1.5 s.
    func poll(_ credential: PullWebCredential, id: String, every interval: Duration = .seconds(2)) async {
        follow(id)
        // Back on screen (the wrist raised, the app back): the last reading
        // stands until the first new one, at most `lifetime`, so the row and
        // a heating block don't flicker while it comes.
        if status != nil { markCurrent() }
        while !Task.isCancelled {
            await read(credential, id: id)
            do { try await Task.sleep(for: interval) } catch { return }
        }
    }

    /// The kettle on screen changed: forget the other one's reading.
    func follow(_ id: String?) {
        guard id != kettleID else { return }
        kettleID = id
        status = nil
        fresh = false
        expiry?.cancel()
        error = nil
        targetTask?.cancel()
        targetTask = nil
        targetSending = false
        settingTarget = false
    }

    func read(_ credential: PullWebCredential, id: String) async {
        #if DEBUG
        if debugFrozen { return }
        #endif
        do {
            let reading = try await PullWebAPI.kettleStatus(credential, id: id)
            apply(reading, id: id)
        } catch {
            // Cancelled: the screen went away, nothing to say.
            guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
            apply(.offline, id: id)
        }
    }

    /// The water read in the last two minutes, to 0.1 °C: lifted to pour,
    /// the kettle reads nothing, so the reading from just before counts.
    func measuredWater(for id: String?, at date: Date = .now) -> Double? {
        guard let id, let measured, measured.id == id, date.timeIntervalSince(measured.at) < 120 else { return nil }
        return (measured.celsius * 10).rounded() / 10
    }

    /// Sends the target a moment after the last change (the temperature
    /// stepper sends one per step otherwise). 40–100 °C, half degrees.
    func sendTarget(_ credential: PullWebCredential, id: String, celsius: Double,
                    after delay: Duration = .milliseconds(700)) {
        guard id == kettleID || kettleID == nil else { return }
        follow(id)
        targetTask?.cancel()
        targetSending = false
        settingTarget = true
        targetTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.targetSending = true
            defer {
                if !Task.isCancelled {
                    self.settingTarget = false
                    self.targetSending = false
                }
            }
            do {
                let reading = try await PullWebAPI.setKettleTarget(credential, id: id, celsius: celsius)
                guard !Task.isCancelled else { return }
                self.error = nil
                self.apply(reading, id: id)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = PullWebError.message(error)
            }
        }
    }

    /// Heat from the Brew screen, to `target` when it's another than the
    /// kettle's: the target first (Pull Web keeps it pending while the
    /// kettle is off and steps it in once it heats), then on; only ever from
    /// a person's hold, double tap or tap. A target still waiting out its
    /// debounce is dropped (this one is newer); one already on its way is
    /// waited for, so it never lands after this one. False, and the kettle
    /// left off, when the target or the heat is refused or can't be sent.
    func heat(_ credential: PullWebCredential, id: String, target: Double?) async -> Bool {
        guard !switching else { return false }
        follow(id)
        switching = true
        switchingOn = true
        defer { switching = false }
        if let pending = targetTask {
            if targetSending { await pending.value } else { pending.cancel() }
            if targetTask == pending {
                targetTask = nil
                targetSending = false
                settingTarget = false
            }
        }
        do {
            if let target {
                let reading = try await PullWebAPI.setKettleTarget(credential, id: id, celsius: target)
                apply(reading, id: id)
            }
            let reading = try await PullWebAPI.setKettlePower(credential, id: id, on: true)
            error = nil
            apply(reading, id: id)
            return true
        } catch {
            self.error = PullWebError.message(error)
            return false
        }
    }

    /// Heat or Switch off: only ever from a person's tap.
    /// False when it didn't go (refused, unreachable, or one already on its way).
    @discardableResult
    func power(_ credential: PullWebCredential, id: String, on: Bool) async -> Bool {
        guard !switching else { return false }
        follow(id)
        switching = true
        switchingOn = on
        defer { switching = false }
        do {
            let reading = try await PullWebAPI.setKettlePower(credential, id: id, on: on)
            error = nil
            apply(reading, id: id)
            return true
        } catch {
            self.error = PullWebError.message(error)
            return false
        }
    }

    private func apply(_ reading: WebKettleStatus, id: String) {
        guard id == kettleID else { return }
        status = reading
        markCurrent()
        if let celsius = reading.tempC, reading.state != "offline" {
            measured = (id, celsius, .now)
        }
    }

    /// The reading on hand counts as current for `lifetime` from now.
    private func markCurrent() {
        fresh = true
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: Self.lifetime) } catch { return }
            self?.fresh = false
        }
    }

    #if DEBUG
    /// Screenshots without a server (`BrewScreenSnapshot`).
    func debugShow(_ reading: WebKettleStatus?, id: String) {
        follow(id)
        status = reading
        fresh = true
        debugFrozen = true
    }

    /// A staged reading stays (no server to read).
    @ObservationIgnored private var debugFrozen = false
    #endif
}
