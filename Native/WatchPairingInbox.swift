#if os(watchOS)
import Foundation
import Observation

@MainActor
@Observable
final class WatchPairingInbox {
    private(set) var credential: PullWebCredential?
    private(set) var isBusy = false
    private(set) var error: String?
    var acceptingPairing = false
    private var storageUnavailable = false

    init() {
        #if DEBUG
        // Screenshots against a local stand-in server, without pairing:
        // `-PullDebugOrigin http://127.0.0.1:8099`, as on the iPhone. Kept in memory only.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-PullDebugOrigin"), arguments.indices.contains(index + 1),
           let origin = try? PullWebAPI.origin(arguments[index + 1]) {
            credential = PullWebCredential(origin: origin, deviceID: "debug", token: "debug")
            return
        }
        #endif
        do { credential = try PullWebKeychain.load() }
        catch {
            storageUnavailable = true
            self.error = WatchPairingState.storageError.message
        }
    }

    var savedState: WatchPairingState {
        if storageUnavailable { return .storageError }
        return credential.map { .paired(origin: $0.origin.absoluteString) } ?? .unpaired
    }

    func receive(_ message: WatchPairingMessage) async -> WatchPairingState {
        if isBusy { return .busy }
        if storageUnavailable || credential != nil { return savedState }
        guard acceptingPairing else { return .notReady }
        guard case let .pair(origin, code) = message else { return .unpaired }

        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let request = try PullPairingRequest(host: origin, code: code)
            let next = try await PullWebAPI.pair(request)
            try PullWebKeychain.save(next)
            credential = next
            return savedState
        } catch PullWebError.status(401) {
            error = WatchPairingState.expired.message
            return .expired
        } catch PullWebError.keychain {
            error = WatchPairingState.storageError.message
            return .storageError
        } catch {
            self.error = PullWebError.message(error)
            return .failed
        }
    }

    func checkPairing() async {
        guard !isBusy else { return }
        if storageUnavailable {
            do {
                credential = try PullWebKeychain.load()
                storageUnavailable = false
            } catch {
                self.error = WatchPairingState.storageError.message
                return
            }
        }
        error = nil
        guard let credential else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await PullWebAPI.checkIdentity(credential)
        } catch PullWebError.status(401) {
            if forget() { error = "Pairing was revoked. Pair again from your iPhone." }
        } catch {
            if !Task.isCancelled { self.error = PullWebError.message(error) }
        }
    }

    @discardableResult
    func forget() -> Bool {
        do {
            try PullWebKeychain.remove()
            credential = nil
            error = nil
            storageUnavailable = false
            return true
        } catch {
            self.error = PullWebError.message(error)
            return false
        }
    }
}
#endif
