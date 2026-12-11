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
    #else
    let inbox = WatchPairingInbox()
    private(set) var tankReading: PullTankReading?

    private func receiveTank(_ data: Data?) {
        tankReading = data.flatMap { try? JSONDecoder().decode(PullTankReading.self, from: $0) }
    }

    #endif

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
        try? WCSession.default.updateApplicationContext(["pullPairingState": data])
    }
    #endif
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
            #endif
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
        Task { @MainActor in receiveState(data) }
    }
    #else
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext["pullTankReading"] as? Data
        Task { @MainActor in receiveTank(data) }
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
