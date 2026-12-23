import Foundation

// Brew mode's records on pull-web (docs/api.md "Filter brews").

/// `GET /brewers`: the owner's named brewers (V60 02, AeroPress Go…).
struct WebBrewer: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let method: String
    var methodLabel: String?
    var note: String?
    var archivedAt: Int?
    var brews: Int?
    /// The chosen drawing's key, nil: automatic (GearPictures.swift).
    var picture: String?
    /// The drawing to show; nil from an older server: no drawing.
    var pictureShown: String?

    var label: String { methodLabel ?? BrewMethod.label(method) ?? method }
}

/// `GET /recipes`: free text, its timed lines parsed as cues by the server.
struct WebRecipe: Codable, Identifiable, Equatable, Sendable {
    struct Cue: Codable, Equatable, Sendable {
        let atS: Int
        let toG: Double?
        let text: String
    }

    let id: String
    let name: String
    let method: String
    var doseDg: Int?
    var waterDg: Int?
    var waterTempC: Double?
    var text: String?
    var cues: [Cue]?
    var sourceUrl: String?
    var archivedAt: Int?
    var brews: Int?

    var brewCues: [BrewCue] {
        if let cues { return cues.map { BrewCue(atS: $0.atS, toG: $0.toG, text: $0.text) } }
        return BrewCue.parse(text ?? "")
    }
}

/// A prep step as the server takes and returns it.
struct WebPrepStep: Codable, Equatable, Sendable {
    let toolId: String
    var setting: String?
    var name: String?
}

/// `GET /brews/defaults?bean_id&brewer_id`: what the next filter brew
/// starts from (the carry-over). Water is the last brew's, as a suggestion;
/// the app always sends the water it brewed with.
struct WebBrewDefaults: Codable, Equatable, Sendable {
    var brewerId: String?
    var method: String?
    var doseDg: Int?
    var waterDg: Int?
    var grinderId: String?
    var grind: String?
    var waterTempC: Double?
    var recipeId: String?
    var recipeText: String?
    /// The last filter brew's kettle, else the default one.
    var kettleId: String?
    var prep: [WebPrepStep]?
}

/// `GET /prep-tools`: every tool with its mode; shot forms offer espresso
/// and both, brew forms filter and both.
struct WebPrepTool: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    var setting: String?
    var note: String?
    /// "espresso", "filter" or "both".
    var mode: String?
    var archivedAt: Int?
    var picture: String?
    var pictureShown: String?

    func offered(in mode: PullMode) -> Bool {
        switch self.mode ?? "espresso" {
        case "both": true
        case "filter": mode == .brew
        default: mode == .pull
        }
    }

    /// The tools a form offers: those of its mode that aren't archived,
    /// plus any the record already uses (archived or not).
    static func offered(_ tools: [WebPrepTool], in mode: PullMode, using: [String] = []) -> [WebPrepTool] {
        tools.filter { using.contains($0.id) || ($0.offered(in: mode) && $0.archivedAt == nil) }
    }
}

/// `GET /brews/{id}/curve`: the scale curve, the taps, and what the curve says.
struct WebBrewCurve: Decodable {
    struct Pour: Decodable, Equatable {
        let startDs: Int
        let endDs: Int
        let fromDg: Int
        let toDg: Int
    }
    struct Bloom: Decodable {
        let s: Int
        let waterDg: Int
    }

    let samples: [[Int]]
    let samplesReceived: Int?
    let samplesTotal: Int?
    /// `[[t_ds, "bloom"], …]`.
    let marks: [BrewCurveMark]?
    let pours: [Pour]?
    let bloom: Bloom?
    let drawdownDs: Int?
    let pourRate: Double?
    let peakRate: Double?
    let flow: [[Double]]?

    var points: [BrewSample] {
        samples.compactMap { $0.count == 2 && $0[0] >= 0 ? BrewSample(t: $0[0], w: $0[1]) : nil }
    }

    var flowPoints: [(seconds: Double, rate: Double)] {
        (flow ?? []).compactMap { pair in
            guard pair.count == 2, pair[0].isFinite, pair[0] >= 0, pair[1].isFinite else { return nil }
            return (pair[0] / 10, pair[1])
        }
    }
}

/// One `[t_ds, kind]` pair.
struct BrewCurveMark: Decodable {
    let t: Int
    let kind: String

    init(from decoder: Decoder) throws {
        var pair = try decoder.unkeyedContainer()
        t = try pair.decode(Int.self)
        kind = try pair.decode(String.self)
    }

    var label: String { BrewMark.Kind(rawValue: kind)?.label ?? "Mark" }
}

/// A brew this device recorded, as it waits in the outbox and goes up with
/// `POST /api/v1/brews` (its own type and directory, so queued espresso
/// shots keep decoding).
struct OwnedBrew: Codable, Equatable, Sendable {
    let id: String
    let startedAt: Int
    let durationDs: Int
    var method: String?
    var brewerId: String?
    var beanId: String?
    var waterDg: Int?
    /// "In the cup": the beverage weight, when it was weighed.
    var yieldDg: Int?
    var doseDg: Int?
    var grinderId: String?
    var grind: String?
    var waterTempC: Double?
    var kettleId: String?
    /// "No kettle" was chosen: sent as `null`, so the carry-over doesn't
    /// put the last brew's kettle on it.
    var noKettle: Bool?
    var recipeId: String?
    var recipeText: String?
    var prep: [WebPrepStep]?
    var rating: Int?
    var note: String?
    var samples: [BrewSample]?
    var samplesTotal: Int?
    var marks: [BrewMark]?

    /// The `POST /brews` body: only what is known, so the server's carry-over
    /// fills the rest (water is never carried over, so it is always sent
    /// when known).
    var uploadBody: [String: Any] {
        var body: [String: Any] = ["id": id, "source": "phone", "started_at": startedAt, "duration_ds": durationDs]
        func put(_ key: String, _ value: Any?) { if let value { body[key] = value } }
        put("method", method)
        put("brewer_id", brewerId)
        put("bean_id", beanId)
        put("water_dg", waterDg)
        put("yield_dg", yieldDg)
        put("dose_dg", doseDg)
        put("grinder_id", grinderId)
        put("grind", grind)
        put("water_temp_c", waterTempC)
        if let kettleId { body["kettle_id"] = kettleId } else if noKettle == true { body["kettle_id"] = NSNull() }
        put("recipe_id", recipeId)
        put("recipe_text", recipeText)
        put("rating", rating)
        put("note", note.flatMap { $0.isEmpty ? nil : $0 })
        if let prep {
            body["prep"] = prep.map { step -> [String: Any] in
                var item: [String: Any] = ["tool_id": step.toolId]
                if let setting = step.setting { item["setting"] = setting }
                return item
            }
        }
        if let samples, !samples.isEmpty {
            body["samples"] = samples.map { [$0.t, $0.w] }
            body["samples_total"] = max(samplesTotal ?? samples.count, samples.count)
        }
        if let marks, !marks.isEmpty { body["marks"] = marks.map { [$0.t, $0.kind.rawValue] as [Any] } }
        return body
    }
}

/// The queue on disk: one JSON file per brew in its own directory.
/// Foundation only, so `scripts/` can test it.
struct OwnedBrewQueue {
    struct Entry: Codable, Equatable {
        let origin: URL
        let deviceID: String
        var brew: OwnedBrew
    }

    let directory: URL

    init(directory: URL) { self.directory = directory }

    /// `Application Support/OwnedBrews`.
    static func standard() throws -> OwnedBrewQueue {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return OwnedBrewQueue(directory: base.appendingPathComponent("OwnedBrews", isDirectory: true))
    }

    private func url(_ id: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(id).appendingPathExtension("json")
    }

    func save(_ entry: Entry) throws {
        try JSONEncoder().encode(entry).write(to: url(entry.brew.id), options: .atomic)
    }

    func entry(_ id: String) -> Entry? {
        guard let url = try? url(id), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    /// Queued brews for this server and device, oldest first.
    func entries(origin: URL, deviceID: String) throws -> [Entry] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let paths = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return paths.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Entry.self, from: Data(contentsOf: $0)) }
            .filter { $0.origin == origin && $0.deviceID == deviceID }
            .sorted { ($0.brew.startedAt, $0.brew.id) < ($1.brew.startedAt, $1.brew.id) }
    }

    func remove(_ id: String) throws {
        let path = try url(id)
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
    }

    /// Changes a brew still waiting (rating, note on the done screen).
    /// False when it has gone up already.
    @discardableResult
    func amend(_ id: String, _ change: (inout OwnedBrew) -> Void) throws -> Bool {
        guard var entry = entry(id) else { return false }
        change(&entry.brew)
        try save(entry)
        return true
    }
}
