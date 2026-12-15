#if os(iOS)
import SwiftUI

@MainActor
@Observable
final class PullWebLibrary {
    private(set) var credential: PullWebCredential?
    private(set) var snapshot: WebSnapshot?
    private(set) var shotTimeZone: TimeZone?
    private var timeZoneRevision = UUID()
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var sessionID = UUID()
    private(set) var hubs: [WebHub]?
    private(set) var hubError: String?
    private(set) var pickError: String?
    private(set) var pendingBeanID: String?
    private var selectedHubID: String?
    private var hubReadID: UUID?
    private var libraryRevision = UUID()
    private var refreshPending = false
    private(set) var recentlyDeletedShot: WebShot?
    private(set) var deletedShotIDs: Set<String> = []
    private(set) var restoredShots: [String: WebShot] = [:]
    private(set) var changingShot = false
    private(set) var restoreError: String?
    private(set) var beanArchiveRevision = UUID()
    private var archivedBeans: [String: WebBean?] = [:]
    private var beanRequests: [String: Task<WebBean?, Error>] = [:]

    private struct BeanCache: Codable {
        let origin: URL
        let deviceID: String
        let beans: [WebBean]
    }
    private static let beanCacheKey = "pullActiveBeanCache"
    private(set) var cachedBeans: [WebBean] = []
    var pullBeans: [WebBean] { snapshot?.beans ?? cachedBeans }

    /// The Brews tab's filter: nil for All, else Pull or Brew (`GET /brews?mode=`).
    private(set) var historyMode: PullMode? = UserDefaults.standard.string(forKey: "brewsListMode").flatMap(PullMode.init)

    func setHistoryMode(_ mode: PullMode?) async {
        guard mode != historyMode else { return }
        historyMode = mode
        UserDefaults.standard.set(mode?.rawValue, forKey: "brewsListMode")
        libraryRevision = UUID()
        if isLoading { refreshPending = true } else { await refreshLibrary() }
    }

    var shotCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shotTimeZone ?? .autoupdatingCurrent
        return calendar
    }

    func shotDate(_ date: Date, includeDay: Bool = true) -> String {
        let calendar = shotCalendar
        return date.formatted(Date.FormatStyle(date: includeDay ? .abbreviated : .omitted, time: .shortened,
                                               calendar: calendar, timeZone: calendar.timeZone))
    }

    var selectedHub: WebHub? {
        guard let hubs else { return nil }
        if hubs.count == 1 { return hubs.first }
        return hubs.first { $0.id == selectedHubID }
    }

    func selectHub(_ id: String) {
        guard pendingBeanID == nil, hubs?.contains(where: { $0.id == id }) == true else { return }
        selectedHubID = id
        pickError = nil
    }

    init() {
        #if DEBUG
        // Screenshots against a local stand-in server, without pairing:
        // `-PullDebugOrigin http://127.0.0.1:8099`. Kept in memory only.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-PullDebugOrigin"), arguments.indices.contains(index + 1),
           let origin = try? PullWebAPI.origin(arguments[index + 1]) {
            credential = PullWebCredential(origin: origin, deviceID: "debug", token: "debug")
            return
        }
        #endif
        do {
            credential = try PullWebKeychain.load()
            if let credential, let data = UserDefaults.standard.data(forKey: Self.beanCacheKey),
               let cache = try? JSONDecoder().decode(BeanCache.self, from: data),
               cache.origin == credential.origin, cache.deviceID == credential.deviceID {
                cachedBeans = cache.beans
            }
        }
        catch { self.error = PullWebError.message(error) }
    }

    func pair(_ pairing: PullPairingRequest) async throws {
        let next: PullWebCredential
        do { next = try await PullWebAPI.pair(pairing) }
        catch PullWebError.status(401) { throw PairingCodeRejected() }
        try Task.checkCancellation()
        try PullWebKeychain.save(next)
        clearData()
        credential = next
    }

    func forget() throws {
        try PullWebKeychain.remove()
        credential = nil
        clearData()
    }

    func refresh() async {
        async let hubRefresh: Void = refreshHubs()
        async let zoneRefresh: Void = refreshShotTimeZone()
        await refreshLibrary()
        await hubRefresh
        await zoneRefresh
    }

    private func refreshShotTimeZone() async {
        guard let credential else { return }
        let session = sessionID
        let revision = timeZoneRevision
        struct Settings: Decodable { let timeZone: String }
        guard let settings: Settings = try? await PullWebAPI.settingsValue(credential, path: ["settings"]),
              !Task.isCancelled, session == sessionID, revision == timeZoneRevision else { return }
        shotTimeZone = TimeZone(identifier: settings.timeZone)
    }

    func applyShotTimeZone(_ identifier: String) {
        timeZoneRevision = UUID()
        shotTimeZone = TimeZone(identifier: identifier)
    }

    func refreshIfPickedBeanIsMissing() async {
        guard let beanID = selectedHub?.pick?.beanId, let snapshot,
              !snapshot.beans.contains(where: { $0.id == beanID }) else { return }
        await refreshLibrary()
    }

    func refreshAfterShotUpload() async {
        libraryRevision = UUID()
        if isLoading { refreshPending = true }
        else { await refreshLibrary() }
    }

    private func refreshLibrary() async {
        guard let credential, !isLoading else { return }
        let session = sessionID
        let revision = libraryRevision
        isLoading = true
        error = nil
        defer {
            if sessionID == session {
                isLoading = false
                if refreshPending {
                    refreshPending = false
                    Task { await self.refreshLibrary() }
                }
            }
        }
        do {
            let mode = historyMode
            let result = try await PullWebAPI.snapshot(credential, mode: mode)
            if sessionID == session, libraryRevision == revision, mode == historyMode, !Task.isCancelled {
                snapshot = result
                cacheBeans(result.beans, credential: credential)
            }
        } catch {
            guard sessionID == session, !Task.isCancelled else { return }
            if !handleRevocation(error, credential: credential) {
                self.error = PullWebError.message(error)
            }
        }
    }

    func historicalBean(_ id: String) async throws -> WebBean? {
        if let bean = snapshot?.beans.first(where: { $0.id == id }) { return bean }
        if let cached = archivedBeans[id] { return cached }
        if let request = beanRequests[id] { return try await request.value }
        guard let credential else { return nil }
        let session = sessionID
        let request = Task { try await PullWebAPI.bean(credential, id: id) }
        beanRequests[id] = request
        defer { if sessionID == session { beanRequests[id] = nil } }
        let bean = try await request.value
        guard sessionID == session else { return nil }
        if let cached = archivedBeans[id] { return cached }
        archivedBeans[id] = .some(bean)
        return bean
    }

    func saveBean(id: String?, fields: [String: Any], session: UUID) async throws -> WebBean {
        guard session == sessionID, let credential else { throw CancellationError() }
        let path = try id.map { try PullWebAPI.settingsRecordPath("beans", id: $0) } ?? ["beans"]
        let bean: WebBean = try await PullWebAPI.updateSettings(credential, path: path,
                                                               method: id == nil ? "POST" : "PATCH", fields: fields)
        guard session == sessionID else { throw CancellationError() }
        guard !bean.id.isEmpty, id == nil || bean.id == id else { throw PullWebError.invalidResponse }
        libraryRevision = UUID()
        archivedBeans[bean.id] = nil
        if let snapshot {
            var beans = snapshot.beans
            if let index = beans.firstIndex(where: { $0.id == bean.id }) {
                beans[index] = bean
            } else if id == nil {
                beans.insert(bean, at: 0)
            }
            self.snapshot = WebSnapshot(beans: beans, shots: snapshot.shots)
        }
        await refreshLibrary()
        return bean
    }

    /// The bag page's drops: only the rating, without reloading the library.
    func rateBean(_ id: String, rating: Int?, session: UUID) async throws -> WebBean {
        let path = try PullWebAPI.settingsRecordPath("beans", id: id)
        let bean: WebBean = try await withCredential(session: session) {
            try await PullWebAPI.updateSettings($0, path: path, method: "PATCH", fields: ["rating": rating as Any? ?? NSNull()])
        }
        guard bean.id == id else { throw PullWebError.invalidResponse }
        applyBean(bean)
        return bean
    }

    func setBeanArchived(_ id: String, archived: Bool, session: UUID) async throws -> WebBean {
        let bean = try await withCredential(session: session) {
            try await PullWebAPI.archiveBean($0, id: id, archived: archived)
        }
        guard bean.id == id, (bean.archivedAt != nil) == archived else { throw PullWebError.invalidResponse }
        applyBean(bean)
        beanArchiveRevision = UUID()
        return bean
    }

    func rebuyBean(_ id: String, roastDate: String?, session: UUID) async throws -> WebBean {
        let bean = try await withCredential(session: session) {
            try await PullWebAPI.rebuyBean($0, id: id, roastDate: roastDate)
        }
        guard bean.id != id, bean.archivedAt == nil else { throw PullWebError.invalidResponse }
        applyBean(bean)
        return bean
    }

    /// The New bag toast's Undo: the bag just added goes again (it has no shots yet).
    func discardNewBag(_ id: String, session: UUID) async throws {
        try await withCredential(session: session) { try await PullWebAPI.deleteBean($0, id: id) }
        libraryRevision = UUID()
        archivedBeans[id] = nil
        let beans = pullBeans.filter { $0.id != id }
        if let snapshot { self.snapshot = WebSnapshot(beans: beans, shots: snapshot.shots) }
        if let credential { cacheBeans(beans, credential: credential) }
    }

    func readArchivedBeans(session: UUID) async throws -> [WebBean] {
        try await withCredential(session: session) { try await PullWebAPI.archivedBeans($0) }
    }

    func reloadBean(_ id: String, session: UUID) async throws -> WebBean {
        let bean = try await withCredential(session: session) {
            guard let bean = try await PullWebAPI.bean($0, id: id) else { throw PullWebError.status(404) }
            return bean
        }
        applyBean(bean)
        return bean
    }

    private func applyBean(_ bean: WebBean) {
        libraryRevision = UUID()
        archivedBeans[bean.id] = .some(bean)
        var beans = pullBeans
        if let index = beans.firstIndex(where: { $0.id == bean.id }) {
            if bean.archivedAt == nil { beans[index] = bean }
            else { beans.remove(at: index) }
        } else if bean.archivedAt == nil {
            beans.insert(bean, at: 0)
        }
        if let snapshot { self.snapshot = WebSnapshot(beans: beans, shots: snapshot.shots) }
        if let credential { cacheBeans(beans, credential: credential) }
    }

    private func cacheBeans(_ beans: [WebBean], credential: PullWebCredential) {
        cachedBeans = beans
        let cache = BeanCache(origin: credential.origin, deviceID: credential.deviceID, beans: beans)
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: Self.beanCacheKey)
        }
    }

    func withCredential<T>(session: UUID, _ action: (PullWebCredential) async throws -> T) async throws -> T {
        guard session == sessionID, let credential else { throw CancellationError() }
        do {
            let result = try await action(credential)
            guard session == sessionID else { throw CancellationError() }
            return result
        } catch {
            guard session == sessionID, !handleRevocation(error, credential: credential) else {
                throw CancellationError()
            }
            throw error
        }
    }

    func deleteShot(_ shot: WebShot, session: UUID) async throws {
        guard !changingShot else { throw CancellationError() }
        changingShot = true
        defer { if sessionID == session { changingShot = false } }
        try await withCredential(session: session) {
            if shot.isBrew { try await PullWebAPI.deleteBrew($0, id: shot.id) }
            else { try await PullWebAPI.deleteShot($0, id: shot.id) }
        }
        libraryRevision = UUID()
        deletedShotIDs.insert(shot.id)
        restoredShots[shot.id] = nil
        recentlyDeletedShot = shot
        restoreError = nil
        if let snapshot {
            self.snapshot = WebSnapshot(beans: snapshot.beans, shots: snapshot.shots.filter { $0.id != shot.id })
        }
    }

    func restoreLastDeletedShot() async {
        guard let deleted = recentlyDeletedShot, !changingShot else { return }
        let session = sessionID
        changingShot = true
        restoreError = nil
        defer { if sessionID == session { changingShot = false } }
        do {
            let shot = try await withCredential(session: session) {
                deleted.isBrew ? try await PullWebAPI.restoreBrew($0, id: deleted.id)
                    : try await PullWebAPI.restoreShot($0, id: deleted.id)
            }
            guard shot.id == deleted.id else { throw PullWebError.invalidResponse }
            libraryRevision = UUID()
            deletedShotIDs.remove(shot.id)
            restoredShots[shot.id] = shot
            recentlyDeletedShot = nil
            if let snapshot {
                self.snapshot = WebSnapshot(beans: snapshot.beans, shots: recentShots(snapshot.shots, inserting: shot))
            }
        } catch {
            if sessionID == session { restoreError = PullWebError.message(error) }
        }
    }

    /// `shots` with `shot` in its place, newest first. `filtered`: the Brews
    /// tab's list, which takes only the kind its filter shows; a bean's page
    /// shows both kinds.
    func recentShots(_ shots: [WebShot], inserting shot: WebShot, limit: Int = PullWebAPI.historyLimit,
                     filtered: Bool = true) -> [WebShot] {
        // Only into a list that shows its kind (All, or its own filter).
        if filtered, let historyMode, (historyMode == .brew) != shot.isBrew { return shots.filter { $0.id != shot.id } }
        return Array(([shot] + shots.filter { $0.id != shot.id }).sorted {
            if $0.date == $1.date { return $0.id > $1.id }
            return $0.date > $1.date
        }.prefix(limit))
    }

    func addManualShot(id: String, fields: [String: Any], session: UUID) async throws -> WebShot {
        guard session == sessionID, let credential else { throw CancellationError() }
        let shot: WebShot = try await PullWebAPI.updateSettings(credential, path: ["shots", "manual"],
                                                               method: "POST", fields: fields)
        guard session == sessionID else { throw CancellationError() }
        guard shot.id == id else { throw PullWebError.invalidResponse }
        libraryRevision = UUID()
        if let snapshot {
            self.snapshot = WebSnapshot(beans: snapshot.beans, shots: recentShots(snapshot.shots, inserting: shot))
        }
        await refreshLibrary()
        return shot
    }

    /// A filter brew typed in on the Add form.
    func addTypedBrew(_ brew: OwnedBrew, session: UUID) async throws -> WebShot {
        let saved = try await withCredential(session: session) {
            try await PullWebAPI.addTypedBrew(brew, credential: $0)
        }
        libraryRevision = UUID()
        if let snapshot {
            self.snapshot = WebSnapshot(beans: snapshot.beans, shots: recentShots(snapshot.shots, inserting: saved))
        }
        await refreshLibrary()
        return saved
    }

    func editShot(id: String, patch: WebShotPatch, session: UUID) async throws -> WebShot {
        guard sessionID == session, let credential else { throw CancellationError() }
        do {
            let updated = try await PullWebAPI.editShot(credential, id: id, patch: patch)
            guard sessionID == session else { throw CancellationError() }
            libraryRevision = UUID()
            if let snapshot {
                self.snapshot = WebSnapshot(beans: snapshot.beans,
                                            shots: snapshot.shots.map { $0.id == id ? updated : $0 })
            }
            return updated
        } catch {
            guard sessionID == session else { throw CancellationError() }
            if handleRevocation(error, credential: credential) { throw CancellationError() }
            throw error
        }
    }

    func editBrew(id: String, patch: WebBrewPatch, session: UUID) async throws -> WebShot {
        let updated = try await withCredential(session: session) {
            try await PullWebAPI.editBrew($0, id: id, patch: patch)
        }
        libraryRevision = UUID()
        if let snapshot {
            self.snapshot = WebSnapshot(beans: snapshot.beans, shots: snapshot.shots.map { $0.id == id ? updated : $0 })
        }
        return updated
    }

    func refreshHubs() async {
        guard let credential, hubReadID == nil, pendingBeanID == nil else { return }
        let readID = UUID()
        hubReadID = readID
        defer { if hubReadID == readID { hubReadID = nil } }
        do {
            let result = try await PullWebAPI.hubs(credential)
            guard hubReadID == readID, !Task.isCancelled else { return }
            applyHubs(result)
        } catch {
            guard hubReadID == readID, !Task.isCancelled else { return }
            if !handleRevocation(error, credential: credential) {
                hubError = PullWebError.message(error)
            }
        }
    }

    func setPick(hubID: String, beanID: String, session: UUID) async -> Bool {
        guard sessionID == session, let credential, let hub = selectedHub, hub.id == hubID,
              pendingBeanID == nil, hubError == nil, hub.pick?.beanId != beanID,
              snapshot?.beans.contains(where: { $0.id == beanID }) == true else { return false }

        // A GET that started before the PUT must not overwrite its readback.
        hubReadID = nil
        pendingBeanID = beanID
        pickError = nil
        defer { if sessionID == session { pendingBeanID = nil } }

        var writeError: String?
        do {
            try await PullWebAPI.setPick(credential, hubID: hubID, beanID: beanID)
        } catch {
            guard sessionID == session, !handleRevocation(error, credential: credential) else { return false }
            writeError = PullWebError.message(error)
        }

        guard sessionID == session else { return false }
        do {
            let result = try await PullWebAPI.hubs(credential)
            guard sessionID == session else { return false }
            applyHubs(result)
            if result.first(where: { $0.id == hubID })?.pick?.beanId == beanID { return true }
            pickError = writeError ?? "The server’s current pick changed. Check it before choosing again."
        } catch {
            guard sessionID == session, !handleRevocation(error, credential: credential) else { return false }
            hubError = PullWebError.message(error)
            pickError = "Could not confirm the pick. Refresh to see the server’s current selection."
        }
        return false
    }

    private func applyHubs(_ result: [WebHub]) {
        hubs = result
        hubError = nil
        if let selectedHubID, !result.contains(where: { $0.id == selectedHubID }) {
            self.selectedHubID = nil
        }
    }

    @discardableResult
    func handleRevocation(_ error: Error, credential: PullWebCredential) -> Bool {
        guard case PullWebError.status(401) = error, self.credential == credential else { return false }
        do {
            try forget()
            self.error = "Pairing expired or was revoked. Pair again in Pull Web."
        } catch {
            self.credential = nil
            clearData()
            self.error = PullWebError.message(error)
        }
        return true
    }

    private func clearData() {
        shotTimeZone = nil
        timeZoneRevision = UUID()
        sessionID = UUID()
        for request in beanRequests.values { request.cancel() }
        beanRequests.removeAll()
        archivedBeans.removeAll()
        recentlyDeletedShot = nil
        deletedShotIDs = []
        restoredShots = [:]
        changingShot = false
        restoreError = nil
        snapshot = nil
        cachedBeans = []
        UserDefaults.standard.removeObject(forKey: Self.beanCacheKey)
        hubs = nil
        selectedHubID = nil
        pendingBeanID = nil
        hubReadID = nil
        hubError = nil
        pickError = nil
        error = nil
        isLoading = false
        refreshPending = false
    }
}

struct PairingCodeRejected: Error {}

#endif
