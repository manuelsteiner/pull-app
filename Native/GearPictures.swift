import Foundation

// The drawings of brewers, machines, prep tools, grinders and kettles
// (docs/api.md, Pull Web's
// pull_domain::pictures). The server matches names to drawings: `picture` on
// a record is the chosen key (nil: automatic), `picture_shown` the one to
// draw. The app keeps no matching rules of its own; the art is in
// Pictures.xcassets (scripts/import-pictures.sh), iPhone and iPad only.

enum GearPictureKind: String, Codable, Sendable {
    case brewer, machine, prep, grinder, kettle

    /// The drawing for a key the app has no art for.
    var plain: String {
        switch self {
        case .brewer: "dripper"
        case .machine: "machine"
        case .prep: "tools"
        case .grinder: "grinder"
        case .kettle: "kettle-stove"
        }
    }
}

/// One drawing to choose from (`GET /pictures`).
struct GearPicture: Codable, Identifiable, Equatable, Sendable {
    let key: String
    let kind: String
    let label: String

    var id: String { key }
}

/// `GET /pictures`: every drawing, in the order to offer them.
struct GearPictureList: Codable, Equatable, Sendable {
    var pictures: [GearPicture]

    func of(_ kind: GearPictureKind) -> [GearPicture] { pictures.filter { $0.kind == kind.rawValue } }

    func label(_ key: String?, kind: GearPictureKind) -> String? {
        guard let key else { return nil }
        return of(kind).first { $0.key == key }?.label
    }
}

enum GearPictureArt {
    /// The asset catalogue's folder (it provides a namespace).
    static let folder = "Pictures"

    /// The asset to draw for `shown` (a record's `picture_shown`): its own
    /// art, else the kind's plain one; nil when there is nothing to draw
    /// (an older server without the field).
    static func asset(_ shown: String?, kind: GearPictureKind, has: (String) -> Bool) -> String? {
        guard let shown, !shown.isEmpty else { return nil }
        let own = "\(folder)/\(shown)"
        return has(own) ? own : "\(folder)/\(kind.plain)"
    }

    /// The form's choice, as sent: nil and "" are both automatic.
    static func chosen(_ picture: String?) -> String? {
        guard let picture, !picture.isEmpty else { return nil }
        return picture
    }

    /// Whether a form has the drawing at the top: a saved record when the
    /// server sent `picture_shown`, a new one once `GET /pictures` answered.
    /// An older server: no drawing, no pencil.
    static func formHasDrawing(isNew: Bool, list: GearPictureList?, savedShown: String?) -> Bool {
        isNew ? list != nil : chosen(savedShown) != nil
    }

    /// What a save sends for `picture`: nil when it didn't change (so it
    /// is left out), "" for automatic. A new record sends a pick only.
    static func field(saved: String?, picked: String?, isNew: Bool) -> String? {
        let was = chosen(saved), now = chosen(picked)
        if isNew { return now }
        guard was != now else { return nil }
        return now ?? ""
    }
}

/// `GET /pictures/match`: what Automatic draws for a thing's fields before
/// it is saved, the same answer `picture_shown` gives after the save.
struct GearPictureMatch: Codable, Equatable, Sendable {
    let key: String
    let label: String?

    /// The query for a kind and its fields: `model` is a machine's, `method`
    /// a brewer's, `type` a kettle's kind (e.g. `stagg_ekg_pro`). Empty
    /// fields are left out. Percent-encoded by hand: a name may hold `&`,
    /// `+`, `=` or accents, and `+` would otherwise read as a space.
    static func query(kind: GearPictureKind, name: String, note: String = "", model: String = "",
                      method: String = "", type: String = "") -> String {
        let pairs: [(String, String)] = [("kind", kind.rawValue), ("name", name), ("note", note),
                                         ("model", model), ("method", method), ("type", type)]
        return pairs.filter { $0.0 == "kind" || $0.0 == "name" || !$0.1.isEmpty }
            .map { "\($0.0)=\(encode($0.1))" }
            .joined(separator: "&")
    }

    /// Unreserved characters (RFC 3986) stay; everything else is escaped as UTF-8.
    static func encode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

/// The drawing at the top of an add or edit form: Automatic follows what's
/// typed (the server's match), a pick by hand stays until it is changed back.
struct GearPictureDraft: Equatable, Sendable {
    let kind: GearPictureKind
    /// The pick by hand; nil: automatic.
    var picked: String?
    /// What Automatic draws, when known: the saved record's `picture_shown`
    /// while it is automatic, then each match. Nil until then.
    var matched: String?
    var matchedLabel: String?

    /// A form's start: a saved record's choice and what the server draws for
    /// it (only an automatic record's `picture_shown` says what Automatic is).
    init(kind: GearPictureKind, saved: String?, shown: String?) {
        self.kind = kind
        picked = GearPictureArt.chosen(saved)
        matched = picked == nil ? GearPictureArt.chosen(shown) : nil
    }

    /// What Automatic draws: the last match, else the kind's plain drawing.
    var automatic: String { matched ?? kind.plain }
    /// The drawing at the top.
    var shown: String { picked ?? automatic }

    /// A match's answer; nil (it failed, or an older server's 404) keeps the
    /// last drawing.
    mutating func apply(_ answer: GearPictureMatch?) {
        guard let answer, !answer.key.isEmpty else { return }
        if answer.key != matched { matchedLabel = nil }
        matched = answer.key
        if let label = answer.label { matchedLabel = label }
    }

    /// After a save: the record's choice, and its drawing when automatic.
    mutating func saved(picture: String?, shown: String?) {
        picked = GearPictureArt.chosen(picture)
        if picked == nil, let shown = GearPictureArt.chosen(shown), shown != matched {
            matched = shown
            matchedLabel = nil
        }
    }

    /// The matched drawing's name: the match's own label, else the list's.
    func automaticLabel(_ list: GearPictureList?) -> String? {
        matchedLabel ?? list?.label(automatic, kind: kind)
    }

    /// VoiceOver's value for the drawing: "Automatic, Niche Zero", or the pick's name.
    func spoken(_ list: GearPictureList?) -> String {
        if let picked { return list?.label(picked, kind: kind) ?? picked }
        return ["Automatic", automaticLabel(list)].compactMap { $0 }.joined(separator: ", ")
    }
}
