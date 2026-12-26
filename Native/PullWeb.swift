#if os(iOS) || os(watchOS)
import Foundation
import Security
import ImageIO
import CryptoKit
import UIKit

#if os(iOS)
/// `GET /stats`, as `pull_service::Overview` (pull-http `manage.rs`).
struct WebStats: Decodable {
    struct Summary: Decodable {
        let shots: Int
        let timeS: Double?
        let ratio: Double?
        let rating: Double?
        let rated: Int
    }
    struct Flow: Decodable {
        let curves: Int
        let firstDropsS: Double?
        let dropsToStopS: Double?
        let meanFlow: Double?
        let peakFlow: Double?
    }
    struct Period: Decodable {
        let start: String
        let shots: Int
    }
    struct Age: Decodable {
        let from: Int
        /// Inclusive; nil for the last, open group.
        let to: Int?
        let summary: Summary
        let flow: Flow
        var label: String { to.map { "\(from)–\($0)" } ?? "\(from)+" }
    }
    struct BeanLine: Decodable {
        let beanId: String?
        let name: String
        let lastAt: Int
        let summary: Summary
    }

    let from: String
    let to: String
    let summary: Summary
    let flow: Flow
    let coffeeG: Double
    let daysWithShots: Int
    /// "week" or "month".
    let period: String
    let periods: [Period]
    /// Shots by local hour, 24 of them.
    let hours: [Int]
    let daysOffRoast: [Age]
    /// Most shots first.
    let beans: [BeanLine]
    /// Filter brews (Brew mode), next to the espresso numbers above.
    let filter: Filter?

    struct Filter: Decodable {
        struct Summary: Decodable {
            let brews: Int
            let rated: Int
            let rating: Double?
            /// Water to coffee.
            let ratio: Double?
            let durationDs: Double?
            let coffeeG: Double?
            let waterG: Double?
        }
        struct Line: Decodable {
            let id: String?
            let name: String
            let summary: Summary
        }

        struct Period: Decodable {
            let start: String
            let brews: Int
        }
        struct BeanLine: Decodable {
            /// The bean's id.
            let id: String
            let name: String
            let summary: Summary
        }

        let summary: Summary
        /// Each most brews first.
        let brewers: [Line]
        let methods: [Line]
        let recipes: [Line]
        /// "week" or "month"; this and the three below are nil on servers
        /// from before 20 Dec.
        let period: String?
        /// Oldest first.
        let periods: [Period]?
        /// Brews by local hour, 24 of them.
        let hours: [Int]?
        /// Most brews first.
        let beans: [BeanLine]?
    }
}
#endif

#if os(iOS)
struct WebHub: Decodable, Identifiable {
    struct Pick: Decodable {
        let beanId: String
        let targetG: Int?
        let seenAt: Int?
    }

    let id: String
    let name: String
    let pick: Pick?
}

struct WebShot: Decodable, Identifiable {
    struct BeanName: Decodable {
        let id: String?
        let name: String?
        let roaster: String?
    }

    let id: String
    let method: String?
    let bean: BeanName?
    struct Equipment: Decodable, Equatable {
        let id: String
        let name: String?
    }
    struct Prep: Decodable, Equatable {
        let toolId: String
        var setting: String
        let name: String?
    }
    struct PreBrew: Decodable {
        let `in`: Double
        let out: Double
    }
    struct Boiler: Decodable {
        let current: Double?
        let target: Double?
    }

    var grinder: Equipment?
    /// The espresso machine the shot was pulled on (`{id, name}`); nil on
    /// older hubs, filter brews and shots without one.
    var machine: Equipment?
    var machineId: String?
    var prep: [Prep]?
    var ratio: Double?
    var preBrew: PreBrew?
    var boiler: Boiler?
    /// Who saved the shot: a hub or one app install (`platform` names which).
    struct Device: Decodable, Equatable {
        let id: String
        let name: String?
        let kind: String?
        let platform: String?
    }
    let device: Device?
    let startedAt: TimeInterval?
    let createdAt: TimeInterval
    let durationDs: Int?
    let yieldDg: Int?
    let targetG: Int?
    let doseDg: Int?
    let grind: String?
    let source: String?
    let ended: String?
    let note: String?
    let rating: Int?

    // Filter brews (`GET /brews`): every shot field plus these; null on a shot.
    /// "pull" or "brew".
    var mode: String?
    var brewer: Equipment?
    var waterDg: Int?
    var waterTempC: Double?
    /// What heated the water (`{id, name}`); nil on a shot or without one.
    var kettle: Equipment?
    var recipe: Equipment?
    var recipeText: String?

    /// A filter brew (Brew mode), not an espresso shot. `/shots` answers
    /// carry no mode: they are espresso.
    var isBrew: Bool { mode == "brew" }

    var date: Date { Date(timeIntervalSince1970: startedAt ?? createdAt) }

    /// One line for where the shot came from, as Pull Web's "Source" row.
    var sourceLabel: String {
        ShotSource.label(source: source, deviceName: device?.name, kind: device?.kind, platform: device?.platform)
    }

    /// How it ended, as Pull Web's "Ended" row; nil without `ended`.
    var endedLabel: String? { ShotSource.ended(source: source, ended: ended) }

    var name: String { bean?.name ?? "Unknown bean" }
}

struct WebShotPatch: Encodable {
    // The outer optional is omission; the inner optional is JSON null.
    var beanId: String??
    var doseDg: Int??
    var grind: String?
    var rating: Int??
    var note: String?
    var yieldDg: Int??
    var grinderId: String??
    /// `.some(nil)` clears the shot's machine.
    var machineId: String??
    var prep: [PrepPatch]?
    /// Replaces both parts; a missing part is stored as null, `.some(nil)` clears.
    var boiler: BoilerPatch??

    struct BoilerPatch: Encodable, Equatable {
        let current: Double?
        let target: Double?

        private enum CodingKeys: String, CodingKey { case current, target }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(current, forKey: .current)
            try values.encode(target, forKey: .target)
        }
    }

    struct PrepPatch: Encodable {
        let toolId: String
        let setting: String
    }

    var isEmpty: Bool { beanId == nil && doseDg == nil && grind == nil && rating == nil && note == nil && yieldDg == nil && grinderId == nil && machineId == nil && prep == nil && boiler == nil }
}

/// `PATCH /brews/{id}`: a missing key leaves a field, null clears it.
struct WebBrewPatch: Encodable {
    var beanId: String??
    var doseDg: Int??
    var grind: String?
    var rating: Int??
    var note: String?
    var yieldDg: Int??
    var grinderId: String??
    var prep: [WebShotPatch.PrepPatch]?
    var method: String?
    var brewerId: String??
    var waterDg: Int??
    var waterTempC: Double??
    /// `null` clears it.
    var kettleId: String??
    var recipeId: String??
    var recipeText: String?
    var startedAt: Int?
    var durationDs: Int?

    var isEmpty: Bool {
        beanId == nil && doseDg == nil && grind == nil && rating == nil && note == nil && yieldDg == nil &&
            grinderId == nil && prep == nil && method == nil && brewerId == nil && waterDg == nil &&
            waterTempC == nil && kettleId == nil && recipeId == nil && recipeText == nil && startedAt == nil &&
            durationDs == nil
    }
}

struct WebCurve: Decodable {
    struct FlowPoint {
        let seconds: Double
        let gramsPerSecond: Double
    }

    let samples: [[Int]]
    let samplesReceived: Int?
    let samplesTotal: Int?
    let firstDropsDs: Int?
    let meanFlow: Double?
    let peakFlow: Double?
    let endFlow: Double?
    private let flow: [[Double]]?

    var points: [ShotSample] { readings.dropFirst(legacyTarePrefix(readings)).compactMap { $0 } }

    private var readings: [ShotSample?] {
        samples.map { pair in
            guard pair.count == 2, pair[0] >= 0 else { return nil }
            return ShotSample(seconds: Double(pair[0]) / 10, grams: Double(pair[1]) / 10)
        }
    }

    var firstDropsSeconds: Double? {
        firstDropsDs.flatMap { $0 >= 0 ? Double($0) / 10 : nil }
    }

    func goalSeconds(_ targetG: Int?) -> Double? {
        let readings = readings
        return firstGoalCrossing(Array(readings.dropFirst(legacyTarePrefix(readings))), targetG: targetG)
    }

    var flowPoints: [FlowPoint] {
        let readings = readings
        let prefix = legacyTarePrefix(readings)
        let removedThrough = prefix > 0 ? readings[prefix - 1]?.seconds : nil
        let points = readings.dropFirst(prefix).compactMap { $0 }
        let gaps = zip(points, points.dropFirst()).compactMap { left, right -> ClosedRange<Double>? in
            guard right.seconds - left.seconds > maximumChartGap, right.seconds - left.seconds <= 2 else { return nil }
            return (right.seconds - 1)...(left.seconds + 1)
        }
        return (flow ?? []).compactMap { pair in
            guard pair.count == 2, pair[0].isFinite, pair[0] >= 0, pair[1].isFinite else { return nil }
            let time = pair[0] / 10
            if let removedThrough, time <= removedThrough + 1 { return nil }
            if gaps.contains(where: { $0.contains(time) }) { return nil }
            return FlowPoint(seconds: time, gramsPerSecond: pair[1])
        }
    }
}

struct WebSnapshot {
    let beans: [WebBean]
    let shots: [WebShot]
}

#endif

struct PullWebCredential: Codable, Equatable {
    let origin: URL
    let deviceID: String
    let token: String
}

/// A request the server refused with its own words (`{"status", "message"}`
/// with 400 or 409): a validation message or a conflict, shown as written.
struct WebServerRefusal: LocalizedError {
    struct Body: Decodable { let message: String }
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

enum PullWebError: LocalizedError {
    case origin, code, rejectedOrigin, invalidResponse, keychain, status(Int)

    var errorDescription: String? {
        switch self {
        case .origin: "Enter the server’s HTTP or HTTPS address, without a path or query."
        case .code: "Enter the eight-character code from Pull Web."
        case .rejectedOrigin: "The server redirected the request. Use its final address."
        case .invalidResponse: "The server returned an unexpected response."
        case .keychain: "Pull could not access its saved pairing in Keychain."
        case .status(401), .status(403): "Access was refused. Check the pairing or pair again."
        case .status(429): "Too many requests. Wait and try again."
        case .status(404): "This item is no longer available."
        case .status: "The server could not complete the request. Try again."
        }
    }

    static func message(_ error: Error) -> String {
        if let error = error as? PullWebError { return error.localizedDescription }
        if let error = error as? WebMachineFailure { return error.localizedDescription }
        if let error = error as? WebServerRefusal { return error.message }
        if (error as? URLError)?.code == .appTransportSecurityRequiresSecureConnection {
            return "This server needs HTTPS. Unencrypted HTTP is allowed for local network addresses."
        }
        return "Could not reach Pull Web or read its response. Check the connection and try again."
    }
}

// API endpoints are rooted at the origin. Redirects are rejected before any second request.
private final class PullWebRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct PullPairingRequest: Hashable {
    let origin: URL
    let code: String

    init(host: String, code: String) throws {
        origin = try PullWebAPI.origin(host)
        let normalized = code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let alphabet = Set("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
        guard normalized.count == 8, normalized.allSatisfy(alphabet.contains) else { throw PullWebError.code }
        self.code = normalized
    }
}

struct PullWebAPI {
    private struct PairBody: Encodable {
        let code: String
        let name: String
        let appVersion: String
        let platform: String
    }

    private struct PairResponse: Decodable {
        let deviceId: String
        let token: String
    }

    private struct Beans: Decodable { let beans: [WebBean] }

    static func activeBeans(_ credential: PullWebCredential) async throws -> [WebBean] {
        let response: Beans = try await read(credential, ["beans"], query: [.init(name: "archived", value: "false")])
        return response.beans
    }

    #if os(iOS)
    private struct Hubs: Decodable { let hubs: [WebHub] }
    private struct Shots: Decodable { let shots: [WebShot]; let next: String? }
    private struct Brews: Decodable { let brews: [WebShot]; let next: String? }
    static let historyLimit = 50
    #endif

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration, delegate: PullWebRedirectPolicy(), delegateQueue: nil)
    }()

    static func origin(_ input: String) throws -> URL {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
              parts.path.isEmpty || parts.path == "/" else { throw PullWebError.origin }
        parts.scheme = scheme
        parts.host = host.lowercased()
        parts.path = ""
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        if let port = parts.port, !(1...65535).contains(port) { throw PullWebError.origin }
        guard let url = parts.url else { throw PullWebError.origin }
        return url
    }

    static func pairingLink(_ url: URL) -> PullPairingRequest? {
        try? pairingRequest(from: url)
    }

    static func pairingRequest(from url: URL) throws -> PullPairingRequest {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "pull", parts.host == "pair", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let items = parts.queryItems,
              items.filter({ $0.name == "host" }).count == 1,
              items.filter({ $0.name == "code" }).count == 1,
              let host = items.first(where: { $0.name == "host" })?.value,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw PullWebError.invalidResponse
        }
        return try PullPairingRequest(host: host, code: code)
    }

    @MainActor
    static func pair(_ pairing: PullPairingRequest) async throws -> PullWebCredential {
        #if os(watchOS)
        let identity = (name: "Apple Watch", platform: "watch")
        #else
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let identity = (name: isPad ? "iPad" : "iPhone", platform: isPad ? "ipad" : "iphone")
        #endif
        return try await redeem(pairing, name: identity.name, platform: identity.platform)
    }

    private static func redeem(_ pairing: PullPairingRequest, name: String, platform: String) async throws -> PullWebCredential {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let body = try encoder.encode(PairBody(
            code: pairing.code, name: name,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1",
            platform: platform
        ))
        let response: PairResponse = try await request(origin: pairing.origin, path: ["pair"], body: body)
        guard !response.token.isEmpty, !response.deviceId.isEmpty else { throw PullWebError.invalidResponse }
        return PullWebCredential(origin: pairing.origin, deviceID: response.deviceId, token: response.token)
    }

    #if os(iOS)
    static func makeWatchCode(_ credential: PullWebCredential) async throws -> PullPairingRequest {
        struct Code: Decodable {
            let code: String
            let expiresAt: TimeInterval
        }
        let response: Code = try await request(origin: credential.origin, path: ["pairing-codes"],
                                                token: credential.token, body: Data("{}".utf8))
        guard response.expiresAt > Date().timeIntervalSince1970 else { throw PullWebError.code }
        return try PullPairingRequest(host: credential.origin.absoluteString, code: response.code)
    }

    /// The beans and the Brews tab's list (`GET /brews?mode=`): shots and
    /// filter brews together, or one of them.
    static func snapshot(_ credential: PullWebCredential, mode: PullMode? = nil) async throws -> WebSnapshot {
        async let beans = activeBeans(credential)
        async let list = brews(credential, mode: mode, limit: historyLimit)
        return try await WebSnapshot(beans: beans, shots: list.brews)
    }

    static func brews(_ credential: PullWebCredential, mode: PullMode?, beanID: String? = nil, brewerID: String? = nil,
                      before: String? = nil, limit: Int) async throws -> (brews: [WebShot], next: String?) {
        var query = [URLQueryItem(name: "mode", value: mode?.apiValue ?? "all"),
                     URLQueryItem(name: "limit", value: String(limit))]
        if let beanID { query.append(.init(name: "bean_id", value: try recordID(beanID))) }
        if let brewerID { query.append(.init(name: "brewer_id", value: try recordID(brewerID))) }
        if let before { query.append(.init(name: "before", value: before)) }
        let reply: Brews = try await read(credential, ["brews"], query: query)
        return (Array(reply.brews.prefix(limit)), reply.next)
    }

    static func brew(_ credential: PullWebCredential, id: String) async throws -> WebShot {
        try await read(credential, ["brews", try recordID(id)])
    }

    static func editBrew(_ credential: PullWebCredential, id: String, patch: WebBrewPatch) async throws -> WebShot {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let brew: WebShot = try await request(origin: credential.origin, path: ["brews", try recordID(id)],
                                             token: credential.token, body: encoder.encode(patch), method: "PATCH")
        guard brew.id == id else { throw PullWebError.invalidResponse }
        return brew
    }

    static func deleteBrew(_ credential: PullWebCredential, id: String) async throws {
        try await removeRecord(credential, path: ["brews", try recordID(id), "delete"], method: "POST")
    }

    static func restoreBrew(_ credential: PullWebCredential, id: String) async throws -> WebShot {
        try await request(origin: credential.origin, path: ["brews", try recordID(id), "restore"],
                          token: credential.token, method: "POST")
    }

    static func brewCurve(_ credential: PullWebCredential, id: String) async throws -> WebBrewCurve? {
        do { return try await read(credential, ["brews", try recordID(id), "curve"]) }
        catch PullWebError.status(404) { return nil }
    }

    static func archivedBeans(_ credential: PullWebCredential) async throws -> [WebBean] {
        let result: Beans = try await read(credential, ["beans"], query: [.init(name: "archived", value: "true")])
        return result.beans
    }

    static func archiveBean(_ credential: PullWebCredential, id: String, archived: Bool) async throws -> WebBean {
        try await request(origin: credential.origin, path: ["beans", try recordID(id), "archive"],
                          token: credential.token, method: archived ? "POST" : "DELETE")
    }

    /// A new bag of the same coffee (Pull Web's "New bag"): a copy, photos and
    /// cutout too, with this roast date (nil: not known yet).
    static func rebuyBean(_ credential: PullWebCredential, id: String, roastDate: String?) async throws -> WebBean {
        let body = try JSONSerialization.data(withJSONObject: ["roast_date": roastDate as Any? ?? NSNull()])
        return try await request(origin: credential.origin, path: ["beans", try recordID(id), "rebuy"],
                                 token: credential.token, body: body, method: "POST")
    }

    /// Only a bean without brews; with shots or filter brews Pull Web answers
    /// 409 (archive instead).
    static func deleteBean(_ credential: PullWebCredential, id: String) async throws {
        try await removeRecord(credential, path: ["beans", try recordID(id)], method: "DELETE")
    }

    static func uploadBeanPhoto(_ credential: PullWebCredential, id: String, data: Data, cutout: Bool) async throws -> String? {
        struct Reply: Decodable { let warning: String? }
        let boundary = UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"image\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let response: Reply = try await request(origin: credential.origin,
            path: ["beans", try recordID(id), cutout ? "cutout" : "photos"], token: credential.token,
            body: body, method: cutout ? "PUT" : "POST", contentType: "multipart/form-data; boundary=\(boundary)",
            settingsErrors: true)
        return response.warning
    }

    static func makeBeanCover(_ credential: PullWebCredential, beanID: String, photoID: String) async throws {
        struct Reply: Decodable { let photos: [WebBean.Artwork] }
        let body = try JSONEncoder().encode(["order": [try recordID(photoID)]])
        let _: Reply = try await request(origin: credential.origin,
            path: ["beans", try recordID(beanID), "photos"], token: credential.token, body: body, method: "PATCH")
    }

    static func removeBeanPhoto(_ credential: PullWebCredential, id: String) async throws {
        try await removeRecord(credential, path: ["images", try recordID(id)], method: "DELETE")
    }

    static func removeBeanCutout(_ credential: PullWebCredential, id: String) async throws {
        try await removeRecord(credential, path: ["beans", try recordID(id), "cutout"], method: "DELETE")
    }

    static func deleteShot(_ credential: PullWebCredential, id: String) async throws {
        try await removeRecord(credential, path: ["shots", try recordID(id), "delete"], method: "POST")
    }

    static func restoreShot(_ credential: PullWebCredential, id: String) async throws -> WebShot {
        try await request(origin: credential.origin, path: ["shots", try recordID(id), "restore"],
                          token: credential.token, method: "POST")
    }

    private static func removeRecord(_ credential: PullWebCredential, path: [String], method: String) async throws {
        struct Empty: Decodable {}
        let _: Empty = try await request(origin: credential.origin, path: path, token: credential.token,
                                         method: method, noContent: Empty())
    }

    static func comparisonShots(_ credential: PullWebCredential, beanID: String?, before: String? = nil,
                                limit: Int) async throws -> (shots: [WebShot], next: String?) {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let beanID { query.append(.init(name: "bean_id", value: try recordID(beanID))) }
        if let before { query.append(.init(name: "before", value: before)) }
        let reply: Shots = try await read(credential, ["shots"], query: query)
        return (Array(reply.shots.prefix(limit)), reply.next)
    }

    /// Pull Web's Stats page (`GET /stats?days=`): the last `days` days, or everything.
    static func stats(_ credential: PullWebCredential, days: Int?) async throws -> WebStats {
        try await read(credential, ["stats"], query: days.map { [.init(name: "days", value: String($0))] } ?? [])
    }

    /// A bean's page: its shots and filter brews together, newest first
    /// (`GET /brews?bean_id`), 30 at a time.
    static func beanHistory(_ credential: PullWebCredential, id: String,
                            before: String? = nil) async throws -> (brews: [WebShot], next: String?) {
        try await brews(credential, mode: nil, beanID: id, before: before, limit: beanHistoryPage)
    }

    static let beanHistoryPage = 30

    /// A bean's dial-in (`GET /stats/beans/{id}` → `dial_in`): nil from an
    /// older server without it.
    static func dialIn(_ credential: PullWebCredential, beanID: String) async throws -> WebDialIn? {
        let reply: WebBeanStatsReply = try await read(credential, ["stats", "beans", try recordID(beanID)])
        return reply.dialIn
    }

    @MainActor private static var pictureLists: [URL: GearPictureList] = [:]

    /// The drawings to choose from (`GET /pictures`), read once per server
    /// while the app runs. Nil from an older server or when it fails: the
    /// forms then show no Picture field.
    @MainActor static func pictures(_ credential: PullWebCredential) async -> GearPictureList? {
        if let cached = pictureLists[credential.origin] { return cached }
        guard let list: GearPictureList = try? await read(credential, ["pictures"]), !list.pictures.isEmpty
        else { return nil }
        pictureLists[credential.origin] = list
        return list
    }

    /// What Automatic draws for unsaved fields (`GET /pictures/match`;
    /// GearPictureMatch.query). Throws when it fails, 404 from an older server.
    static func pictureMatch(_ credential: PullWebCredential, query: String) async throws -> GearPictureMatch {
        try await request(origin: credential.origin, path: ["pictures", "match"], encodedQuery: query, token: credential.token)
    }

    static func bean(_ credential: PullWebCredential, id: String) async throws -> WebBean? {
        do { return try await read(credential, ["beans", try recordID(id)]) }
        catch PullWebError.status(404) { return nil }
    }

    #endif

    struct LastShot: Decodable { let lastShotDs: Int? }

    /// A filter brew's times and what it was made with, for the done
    /// screen's comparison (BrewComparable), on the watch too.
    struct BrewTime: Decodable, Sendable {
        struct Ref: Decodable, Sendable { let id: String? }
        let id: String
        let bean: Ref?
        let brewer: Ref?
        let recipe: Ref?
        let startedAt: TimeInterval?
        let createdAt: TimeInterval?
        let durationDs: Int?
        /// For the next brew's temperature (BrewBag): what it recorded, and its method.
        var waterTempC: Double?
        var method: String?
    }

    private struct BrewTimes: Decodable { let brews: [BrewTime] }

    /// The last filter brews with this bag (and brewer, when set), newest
    /// first (`GET /brews?mode=brew&bean_id&brewer_id&limit`). Brew mode
    /// asks for every brewer: one list serves the time and the temperature.
    static func brewTimes(_ credential: PullWebCredential, beanID: String, brewerID: String?,
                          limit: Int) async throws -> [BrewTime] {
        var query = [URLQueryItem(name: "mode", value: "brew"), URLQueryItem(name: "limit", value: String(limit)),
                     URLQueryItem(name: "bean_id", value: try recordID(beanID))]
        if let brewerID { query.append(.init(name: "brewer_id", value: try recordID(brewerID))) }
        let reply: BrewTimes = try await read(credential, ["brews"], query: query)
        return reply.brews
    }

    /// The bag's `last_shot_ds` now (null: no shot yet), for the done screen's
    /// comparison. Read when a shot starts, so it can't be that shot.
    static func lastShot(_ credential: PullWebCredential, beanID: String) async throws -> LastShot {
        try await read(credential, ["beans", try recordID(beanID)])
    }

    @MainActor private static let thumbnails: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        #if os(watchOS)
        cache.totalCostLimit = 4 * 1024 * 1024
        #else
        cache.totalCostLimit = 12 * 1024 * 1024
        #endif
        return cache
    }()

    private static func thumbnailURL(origin: URL, path: String, cutout: Bool) throws -> URL? {
        try fileURL(origin: origin, path: path, variant: cutout ? "hub" : "thumb")
    }

    private static func fileURL(origin: URL, path: String, variant: String) throws -> URL? {
        guard var parts = URLComponents(string: path), parts.scheme == nil, parts.host == nil,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return nil }
        let segments = parts.path.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count == 3, segments[0].isEmpty, segments[1] == "files",
              (try? recordID(String(segments[2]))) != nil,
              parts.queryItems?.allSatisfy({ $0.name == "v" }) != false,
              (parts.queryItems?.count ?? 0) <= 1 else { return nil }

        parts.queryItems = (parts.queryItems ?? []) + [.init(name: "variant", value: variant)]
        let base = try Self.origin(origin.absoluteString)
        return parts.url(relativeTo: base)?.absoluteURL
    }

    @MainActor static func cachedThumbnail(origin: URL, path: String, cutout: Bool) -> UIImage? {
        guard let url = try? thumbnailURL(origin: origin, path: path, cutout: cutout) else { return nil }
        if let hit = thumbnails.object(forKey: url as NSURL) { return hit }
        return storedThumbnail(url)
    }

    /// Bag art on disk too (Caches/BeanArt), so the bean list kept from the
    /// last refresh (`pullActiveBeanCache`) keeps its art after a relaunch
    /// while the hub can't be reached. A file URL carries its version
    /// (`?v=`), so a stored file never goes stale.
    private static let thumbnailFolder: URL? = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("BeanArt", isDirectory: true)

    private static func thumbnailFile(_ url: URL) -> URL? {
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return thumbnailFolder?.appendingPathComponent(name + ".png")
    }

    /// Files looked for and not found this launch: a view body asks often.
    @MainActor private static var storedMisses: Set<URL> = []

    @MainActor private static func storedThumbnail(_ url: URL) -> UIImage? {
        guard !storedMisses.contains(url) else { return nil }
        guard let file = thumbnailFile(url), let data = try? Data(contentsOf: file),
              let image = UIImage(data: data), let cgImage = image.cgImage else {
            storedMisses.insert(url)
            return nil
        }
        thumbnails.setObject(image, forKey: url as NSURL, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }

    private static func storeThumbnail(_ image: UIImage, for url: URL) {
        guard let folder = thumbnailFolder, let file = thumbnailFile(url), let data = image.pngData() else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    @MainActor private static var thumbnailRequests: [URL: Task<UIImage?, Error>] = [:]

    #if DEBUG
    /// Screenshots (BrewScreenSnapshot): a bag's art without a server.
    @MainActor static func debugSeedThumbnail(origin: URL, path: String, cutout: Bool, image: UIImage) {
        guard let url = try? thumbnailURL(origin: origin, path: path, cutout: cutout) else { return }
        thumbnails.setObject(image, forKey: url as NSURL, cost: 1)
    }
    #endif

    @MainActor static func thumbnail(origin: URL, path: String, cutout: Bool) async throws -> UIImage? {
        guard let url = try thumbnailURL(origin: origin, path: path, cutout: cutout) else { return nil }
        if let hit = thumbnails.object(forKey: url as NSURL) ?? storedThumbnail(url) { return hit }

        if let request = thumbnailRequests[url] { return try await request.value }
        let request = Task {
            let image = try await downloadThumbnail(url, maximumPixelSize: thumbnailPixels, limit: 4 * 1024 * 1024)
            if let image {
                await Task.detached(priority: .utility) { storeThumbnail(image, for: url) }.value
                storedMisses.remove(url)
            }
            return image
        }
        thumbnailRequests[url] = request
        defer { thumbnailRequests[url] = nil }
        return try await request.value
    }

    #if os(watchOS)
    private static let thumbnailPixels = 128
    #else
    private static let thumbnailPixels = 320
    #endif

    /// A bean photo at full-screen size (the `large` variant), for the photo viewer.
    @MainActor static func largePhoto(origin: URL, path: String) async throws -> UIImage? {
        guard let url = try fileURL(origin: origin, path: path, variant: "large") else { return nil }
        if let hit = thumbnails.object(forKey: url as NSURL) { return hit }
        return try await downloadThumbnail(url, maximumPixelSize: 2400, limit: 16 * 1024 * 1024)
    }

    private static func downloadThumbnail(_ url: URL, maximumPixelSize: Int, limit: Int) async throws -> UIImage? {
        // /files is public. Reuse the redirect-rejecting session without a bearer.
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.hasPrefix("image/") == true, data.count <= limit,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
              ] as CFDictionary) else { return nil }
        let thumbnail = UIImage(cgImage: image)
        let cost = image.bytesPerRow * image.height
        await MainActor.run { thumbnails.setObject(thumbnail, forKey: url as NSURL, cost: cost) }
        return thumbnail
    }

    // MARK: Brew mode (iPhone, iPad and watch)

    static func brewers(_ credential: PullWebCredential) async throws -> [WebBrewer] {
        struct Reply: Decodable { let brewers: [WebBrewer] }
        let reply: Reply = try await read(credential, ["brewers"])
        return reply.brewers
    }

    static func recipes(_ credential: PullWebCredential) async throws -> [WebRecipe] {
        struct Reply: Decodable { let recipes: [WebRecipe] }
        let reply: Reply = try await read(credential, ["recipes"])
        return reply.recipes
    }

    #if os(iOS)
    /// Settings' Brewers and Recipes: `POST /brewers`, `PATCH /brewers/{id}`
    /// (and the same for recipes). Refusals come back with the server's own
    /// words ("There is already a brewer named V60.").
    static func saveGear<T: Decodable>(_ credential: PullWebCredential, resource: String, id: String?,
                                      fields: [String: Any]) async throws -> T {
        let path = try id.map { [resource, try recordID($0)] } ?? [resource]
        let body = try JSONSerialization.data(withJSONObject: fields)
        return try await request(origin: credential.origin, path: path, token: credential.token, body: body,
                                 method: id == nil ? "POST" : "PATCH", serverMessages: true)
    }

    /// `DELETE /brewers/{id}` or `/recipes/{id}`. A brewer a brew used is
    /// refused with 409 (`WebServerRefusal.status`): archive it instead.
    static func deleteGear(_ credential: PullWebCredential, resource: String, id: String) async throws {
        struct Empty: Decodable {}
        let _: Empty = try await request(origin: credential.origin, path: [resource, try recordID(id)],
                                         token: credential.token, method: "DELETE", noContent: Empty(),
                                         serverMessages: true)
    }
    #endif

    // MARK: Kettles (always through pull-web, never to the kettle)

    static func kettles(_ credential: PullWebCredential) async throws -> [WebKettle] {
        struct Reply: Decodable { let kettles: [WebKettle] }
        let reply: Reply = try await read(credential, ["kettles"])
        return reply.kettles
    }

    /// A smart kettle now. Unreachable is `state: "offline"`, not an error.
    static func kettleStatus(_ credential: PullWebCredential, id: String) async throws -> WebKettleStatus {
        try await read(credential, ["kettles", try recordID(id), "status"])
    }

    /// `PUT /kettles/{id}/target`: 40–100 °C in half degrees. Only from a person's change.
    static func setKettleTarget(_ credential: PullWebCredential, id: String, celsius: Double) async throws -> WebKettleStatus {
        let body = try JSONSerialization.data(withJSONObject: ["target_c": KettleText.target(celsius)])
        return try await request(origin: credential.origin, path: ["kettles", try recordID(id), "target"],
                                 token: credential.token, body: body, method: "PUT", serverMessages: true)
    }

    /// `POST /kettles/{id}/heat` or `/off`: only ever on a person's tap.
    static func setKettlePower(_ credential: PullWebCredential, id: String, on: Bool) async throws -> WebKettleStatus {
        try await request(origin: credential.origin, path: ["kettles", try recordID(id), on ? "heat" : "off"],
                          token: credential.token, method: "POST", serverMessages: true)
    }

    #if os(iOS)
    static func kettleSettings(_ credential: PullWebCredential, id: String) async throws -> WebKettleSettings {
        try await request(origin: credential.origin, path: ["kettles", try recordID(id), "settings"],
                          token: credential.token, serverMessages: true)
    }

    /// `PUT /kettles/{id}/settings` with only what changed.
    static func updateKettleSettings(_ credential: PullWebCredential, id: String,
                                     fields: [String: Any]) async throws -> WebKettleSettings {
        let body = try JSONSerialization.data(withJSONObject: fields)
        return try await request(origin: credential.origin, path: ["kettles", try recordID(id), "settings"],
                                 token: credential.token, body: body, method: "PUT", serverMessages: true)
    }
    #endif

    /// Every prep tool with its mode; the forms filter (`WebPrepTool.offered`).
    static func prepTools(_ credential: PullWebCredential) async throws -> [WebPrepTool] {
        struct Reply: Decodable { let prepTools: [WebPrepTool] }
        let reply: Reply = try await read(credential, ["prep-tools"], query: [.init(name: "mode", value: "all")])
        return reply.prepTools
    }

    static func brewDefaults(_ credential: PullWebCredential, beanID: String?, brewerID: String?) async throws -> WebBrewDefaults {
        var query: [URLQueryItem] = []
        if let beanID { query.append(.init(name: "bean_id", value: try recordID(beanID))) }
        if let brewerID { query.append(.init(name: "brewer_id", value: try recordID(brewerID))) }
        return try await read(credential, ["brews", "defaults"], query: query)
    }

    /// `POST /brews`, idempotent: 201 the first time, 200 for a repeat.
    /// Returns whether the server left the curve out.
    static func uploadOwnedBrew(_ brew: OwnedBrew, credential: PullWebCredential) async throws -> Bool {
        struct Reply: Decodable { let id: String; let samplesIgnored: Bool? }
        let body = try JSONSerialization.data(withJSONObject: brew.uploadBody)
        let reply: Reply = try await request(origin: credential.origin, path: ["brews"],
                                             token: credential.token, body: body)
        guard reply.id == brew.id else { throw PullWebError.invalidResponse }
        return reply.samplesIgnored == true
    }

    #if os(iOS)
    /// `POST /brews` for a brew typed in on the Add form: no `source` (it was
    /// not recorded on this phone), no curve. Returns the saved brew.
    static func addTypedBrew(_ brew: OwnedBrew, credential: PullWebCredential) async throws -> WebShot {
        var fields = brew.uploadBody
        fields["source"] = nil
        let body = try JSONSerialization.data(withJSONObject: fields)
        let saved: WebShot = try await request(origin: credential.origin, path: ["brews"],
                                               token: credential.token, body: body)
        guard saved.id == brew.id else { throw PullWebError.invalidResponse }
        return saved
    }
    #endif

    /// Rating and note from the done screen, once the brew is on the server.
    static func rateBrew(_ credential: PullWebCredential, id: String, rating: Int?, note: String) async throws {
        struct Reply: Decodable { let id: String }
        let body = try JSONSerialization.data(withJSONObject: ["rating": rating as Any? ?? NSNull(), "note": note])
        let reply: Reply = try await request(origin: credential.origin, path: ["brews", try recordID(id)],
                                             token: credential.token, body: body, method: "PATCH")
        guard reply.id == id else { throw PullWebError.invalidResponse }
    }

    static func micraToken(_ credential: PullWebCredential, machineID: String) async throws -> Data? {
        struct Response: Decodable { let id: String; let bleToken: String? }
        let response: Response = try await request(origin: credential.origin,
                                                   path: machinePath(machineID, "ble-token"), token: credential.token)
        guard response.id == machineID else { throw PullWebError.invalidResponse }
        guard let token = response.bleToken else { return nil }
        guard token.utf8.count == 64, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw PullWebError.invalidResponse
        }
        return Data(token.utf8)
    }

    #if os(iOS)
    static func settingsRecordPath(_ resource: String, id: String) throws -> [String] {
        [resource, try recordID(id)]
    }

    static func revokeDevice(_ credential: PullWebCredential, id: String) async throws {
        struct NoContent: Decodable {}
        guard id != credential.deviceID else { throw PullWebError.invalidResponse }
        let _: NoContent = try await request(origin: credential.origin, path: settingsRecordPath("devices", id: id),
                                             token: credential.token, method: "DELETE", noContent: NoContent())
    }

    static func hubs(_ credential: PullWebCredential) async throws -> [WebHub] {
        let response: Hubs = try await read(credential, ["hubs"])
        return response.hubs
    }

    static func setPick(_ credential: PullWebCredential, hubID: String, beanID: String) async throws {
        struct PickBody: Encodable { let bean_id: String }
        struct Response: Decodable { let ok: Bool?; let pick: WebHub.Pick? }

        guard !hubID.isEmpty, hubID.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw PullWebError.invalidResponse }

        let body = try JSONEncoder().encode(PickBody(bean_id: beanID))
        let response: Response = try await request(origin: credential.origin, path: ["hubs", hubID, "pick"],
                                                   token: credential.token, body: body, method: "PUT")
        guard response.ok == true || response.pick?.beanId == beanID else {
            throw PullWebError.invalidResponse
        }
    }

    static func shot(_ credential: PullWebCredential, id: String) async throws -> WebShot {
        try await read(credential, ["shots", try recordID(id)])
    }

    static func editShot(_ credential: PullWebCredential, id: String, patch: WebShotPatch) async throws -> WebShot {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let shot: WebShot = try await request(origin: credential.origin, path: ["shots", try recordID(id)],
                                             token: credential.token, body: encoder.encode(patch), method: "PATCH")
        guard shot.id == id else { throw PullWebError.invalidResponse }
        return shot
    }

    static func curve(_ credential: PullWebCredential, id: String) async throws -> WebCurve? {
        do { return try await read(credential, ["shots", try recordID(id), "curve"]) }
        catch PullWebError.status(404) { return nil }
    }

    #else
    static func checkIdentity(_ credential: PullWebCredential) async throws {
        struct Identity: Decodable {
            let deviceId: String
            let kind: String
        }
        let identity: Identity = try await read(credential, ["me"])
        guard identity.deviceId == credential.deviceID, identity.kind == "phone" else {
            throw PullWebError.status(401)
        }
    }
    #endif

    static func uploadOwnedCare(_ care: OwnedCareRun, credential: PullWebCredential) async throws {
        struct Reply: Decodable { let id: String }
        let body = try JSONSerialization.data(withJSONObject: [
            "id": care.id, "kind": care.kind, "at": care.at, "cycles": care.cycles, "duration_s": care.durationS
        ])
        let reply: Reply = try await request(origin: credential.origin,
                                             path: machinePath(care.machineID, "care", "runs"),
                                             token: credential.token, body: body)
        guard reply.id == care.id else { throw PullWebError.invalidResponse }
    }

    static func uploadOwnedShot(_ shot: OwnedStopperShot, credential: PullWebCredential) async throws -> Bool {
        struct Reply: Decodable { let id: String; let samplesIgnored: Bool? }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        var fields = try JSONSerialization.jsonObject(with: encoder.encode(shot)) as? [String: Any] ?? [:]
        fields["source"] = shot.source
        let body = try JSONSerialization.data(withJSONObject: fields)
        let reply: Reply = try await request(origin: credential.origin, path: ["shots"],
                                             token: credential.token, body: body)
        guard reply.id == shot.id else { throw PullWebError.invalidResponse }
        return reply.samplesIgnored == true
    }

    static func settingsValue<T: Decodable>(_ credential: PullWebCredential, path: [String],
                                           query: [URLQueryItem] = []) async throws -> T {
        try await request(origin: credential.origin, path: path, query: query, token: credential.token,
                          settingsErrors: true)
    }

    static func updateSettings<T: Decodable>(_ credential: PullWebCredential, path: [String],
                                             method: String, fields: [String: Any]? = nil) async throws -> T {
        let body = try fields.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await request(origin: credential.origin, path: path, token: credential.token,
                                 body: body, method: method, settingsErrors: true)
    }

    static func machinePath(_ id: String, _ tail: String...) throws -> [String] {
        ["machines", try recordID(id)] + tail
    }

    private static func recordID(_ id: String) throws -> String {
        guard id.utf8.count == 15, id.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) })
        else { throw PullWebError.invalidResponse }
        return id
    }

    private static func read<Value: Decodable>(
        _ credential: PullWebCredential, _ path: [String], query: [URLQueryItem] = []
    ) async throws -> Value {
        try await request(origin: credential.origin, path: path, query: query, token: credential.token)
    }

    private static func request<Value: Decodable>(
        origin: URL, path: [String], query: [URLQueryItem] = [], encodedQuery: String? = nil, token: String? = nil,
        body: Data? = nil, method: String? = nil, contentType: String = "application/json", settingsErrors: Bool = false, noContent: Value? = nil,
        serverMessages: Bool = false
    ) async throws -> Value {
        let origin = try Self.origin(origin.absoluteString)
        var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        parts.path = "/api/v1/" + path.joined(separator: "/")
        parts.queryItems = query.isEmpty ? nil : query
        if let encodedQuery { parts.percentEncodedQuery = encodedQuery }
        guard let url = parts.url else { throw PullWebError.origin }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpMethod = method ?? (body == nil ? "GET" : "POST")
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw PullWebError.invalidResponse }
        if (300..<400).contains(response.statusCode) { throw PullWebError.rejectedOrigin }
        guard (200..<300).contains(response.statusCode) else {
            if settingsErrors, let failure = try? JSONDecoder().decode(WebMachineFailure.self, from: data),
               failure.error != nil, [400, 409, 502].contains(response.statusCode) { throw failure }
            if serverMessages, [400, 409].contains(response.statusCode),
               let refusal = try? JSONDecoder().decode(WebServerRefusal.Body.self, from: data),
               !refusal.message.isEmpty {
                throw WebServerRefusal(status: response.statusCode, message: refusal.message)
            }
            throw PullWebError.status(response.statusCode)
        }
        if let noContent {
            guard response.statusCode == 204 else { throw PullWebError.invalidResponse }
            return noContent
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(Value.self, from: data) }
        catch { throw PullWebError.invalidResponse }
    }
}

enum PullWebKeychain {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.pull.native.pull-web",
            kSecAttrAccount as String: "device-pairing"
        ]
    }

    static func load() throws -> PullWebCredential? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let credential = try? JSONDecoder().decode(PullWebCredential.self, from: data)
        else { throw PullWebError.keychain }
        return credential
    }

    static func save(_ credential: PullWebCredential) throws {
        let data = try JSONEncoder().encode(credential)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw PullWebError.keychain }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw PullWebError.keychain }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PullWebError.keychain }
    }
}
#endif
