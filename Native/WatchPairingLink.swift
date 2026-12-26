import Foundation
import Observation
@preconcurrency import WatchConnectivity

enum WatchPairingMessage: Codable, Sendable {
    case status
    case pair(origin: String, code: String)
}

enum WatchPairingState: Codable, Equatable, Sendable {
    case unpaired, notReady, busy, expired, failed, storageError
    case paired(origin: String)

    var message: String {
        switch self {
        case .unpaired: "Apple Watch is ready to pair."
        case .notReady: "Open PULL Settings on your Apple Watch and keep it awake."
        case .busy: "The Watch is working on a pairing request. Check again in a moment."
        case .expired: "The pairing code expired or was used. Check the Watch, then try again."
        case .failed: "The Watch could not complete pairing. Check its connection to Pull Web."
        case .storageError: "The Watch could not access its saved pairing in Keychain."
        case let .paired(origin): "Apple Watch is paired with \(origin)."
        }
    }
}

@MainActor
@Observable
final class WatchPairingLink: NSObject {
    static let shared = WatchPairingLink()

    private(set) var activated = false
    private(set) var reachable = false
    var supported: Bool { WCSession.isSupported() }
    #if os(iOS)
    private(set) var hasWatch = false
    private(set) var hasWatchApp = false
    private(set) var reportedState: WatchPairingState?
    private(set) var connectionID = UUID()
    private struct Pending {
        let id: UUID
        let continuation: CheckedContinuation<WatchPairingState, Error>
    }
    private var pending: Pending?
    func publishTank(_ reading: PullTankReading?) {
        guard hasWatchApp else { return }
        var context = WCSession.default.applicationContext
        context["pullTankReading"] = reading.flatMap { try? JSONEncoder().encode($0) }
        try? WCSession.default.updateApplicationContext(context)
    }
    /// The watch app gets the brew mirror now, so it buzzes a step itself
    /// (BrewMirrorScreen). `isReachable` on the iPhone: the watch's
    /// extension is running and reachable, which is in front, or kept
    /// running at a high priority in the background (Apple: "for example,
    /// during a workout session"), not only in front and awake.
    var watchAppReachable: Bool {
        activated && hasWatchApp && WCSession.default.isReachable
    }

    /// A brew running on this phone, for the watch (BrewMirror). A message
    /// while the watch app is reachable; the context too when `durable`
    /// (start, step, end), so a watch app opened later finds it.
    func publishBrew(_ mirror: BrewMirror, durable: Bool) {
        guard activated, hasWatchApp, let data = mirror.encoded() else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage([BrewMirror.key: data], replyHandler: nil, errorHandler: nil)
        }
        if durable {
            var context = WCSession.default.applicationContext
            context[BrewMirror.key] = data
            try? WCSession.default.updateApplicationContext(context)
        }
    }
    #else
    let inbox = WatchPairingInbox()
    private(set) var tankReading: PullTankReading?
    /// The iPhone's running brew, mirrored (the newest by its send time).
    private(set) var brewMirror: BrewMirror?

    private func receiveBrew(_ value: Any?) {
        guard let mirror = BrewMirror.decode(value) else { return }
        if let current = brewMirror, current.sentAt > mirror.sentAt { return }
        brewMirror = mirror
    }

    private func receiveTank(_ data: Data?) {
        tankReading = data.flatMap { try? JSONDecoder().decode(PullTankReading.self, from: $0) }
    }

    #endif

    /// Pull or Brew, for the other device's mode switch. Merged into the
    /// application context, which also carries the tank reading (iPhone)
    /// or the pairing state (watch).
    func publishMode(_ mode: PullMode, at: Double) {
        guard activated else { return }
        #if os(iOS)
        guard hasWatchApp else { return }
        #endif
        var context = WCSession.default.applicationContext
        context["pullMode"] = ["mode": mode.rawValue, "at": at] as [String: Any]
        try? WCSession.default.updateApplicationContext(context)
    }

    private static func receiveMode(_ value: Any?) {
        guard let value = value as? [String: Any], let raw = value["mode"] as? String,
              let mode = PullMode(rawValue: raw), let at = value["at"] as? Double else { return }
        PullModeStore.shared.receive(mode, at: at)
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate !== self { session.delegate = self }
        if session.activationState != .activated { session.activate() }
        updateFlags()
    }

    private func updateFlags() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        activated = session.activationState == .activated
        reachable = activated && session.isReachable
        #if os(iOS)
        hasWatch = activated && session.isPaired
        hasWatchApp = hasWatch && session.isWatchAppInstalled
        if !hasWatchApp { reportedState = nil }
        #endif
    }

    #if os(iOS)
    enum LinkError: Error { case unavailable, noReply }

    func request(_ message: WatchPairingMessage) async throws -> WatchPairingState {
        updateFlags()
        guard hasWatchApp, reachable, pending == nil else { throw LinkError.unavailable }
        let data = try JSONEncoder().encode(message)
        return try await withCheckedThrowingContinuation { continuation in
            let id = UUID()
            pending = Pending(id: id, continuation: continuation)
            WCSession.default.sendMessageData(data) { [weak self] reply in
                let state = try? JSONDecoder().decode(WatchPairingState.self, from: reply)
                Task { @MainActor in
                    self?.finish(id, state.map(Result.success) ?? .failure(LinkError.noReply))
                }
            } errorHandler: { [weak self] _ in
                Task { @MainActor in self?.finish(id, .failure(LinkError.noReply)) }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(18))
                self?.finish(id, .failure(LinkError.noReply))
            }
        }
    }

    private func finish(_ id: UUID, _ result: Result<WatchPairingState, Error>) {
        guard let pending, pending.id == id else { return }
        self.pending = nil
        if case let .success(state) = result { reportedState = state }
        pending.continuation.resume(with: result)
    }

    private func receiveState(_ data: Data?) {
        guard let data, let state = try? JSONDecoder().decode(WatchPairingState.self, from: data) else { return }
        reportedState = state
    }
    #else
    func publishState() {
        guard activated, let data = try? JSONEncoder().encode(inbox.savedState) else { return }
        var context = WCSession.default.applicationContext
        context["pullPairingState"] = data
        try? WCSession.default.updateApplicationContext(context)
    }
    #endif
}

/// The context's plist dictionary, carried to the main actor.
private struct ModeValue: @unchecked Sendable {
    let value: Any?
    init(_ value: Any?) { self.value = value }
}

extension WatchPairingLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            updateFlags()
            #if os(iOS)
            if hasWatchApp { receiveState(WCSession.default.receivedApplicationContext["pullPairingState"] as? Data) }
            #else
            publishState()
            receiveTank(WCSession.default.receivedApplicationContext["pullTankReading"] as? Data)
            receiveBrew(WCSession.default.receivedApplicationContext[BrewMirror.key])
            #endif
            Self.receiveMode(WCSession.default.receivedApplicationContext["pullMode"])
            let mirror = PullModeStore.shared.mirror
            if mirror.at > 0 { publishMode(mirror.mode, at: mirror.at) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in updateFlags() }
    }

    #if os(iOS)
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in updateFlags() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in
            connectionID = UUID()
            reportedState = nil
            updateFlags()
            if let pending { finish(pending.id, .failure(LinkError.noReply)) }
        }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in activate() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext["pullPairingState"] as? Data
        let mode = ModeValue(applicationContext["pullMode"])
        Task { @MainActor in
            receiveState(data)
            Self.receiveMode(mode.value)
        }
    }
    #else
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext["pullTankReading"] as? Data
        let mode = ModeValue(applicationContext["pullMode"])
        let brew = applicationContext[BrewMirror.key] as? Data
        Task { @MainActor in
            receiveTank(data)
            Self.receiveMode(mode.value)
            receiveBrew(brew)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let brew = message[BrewMirror.key] as? Data
        Task { @MainActor in receiveBrew(brew) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        let message = try? JSONDecoder().decode(WatchPairingMessage.self, from: messageData)
        let reply = SessionReply(send: replyHandler)
        Task { @MainActor in
            let state: WatchPairingState
            if let message { state = await inbox.receive(message) }
            else { state = .failed }
            publishState()
            reply.send((try? JSONEncoder().encode(state)) ?? Data())
        }
    }

    // WCSession supports replying asynchronously. The system callback is called once.
    private struct SessionReply: @unchecked Sendable {
        let send: (Data) -> Void
    }
    #endif
}
