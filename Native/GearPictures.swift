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

    /// What a save sends for `picture`: nil when it didn't change (so it
    /// is left out), "" for automatic. A new record sends a pick only.
    static func field(saved: String?, picked: String?, isNew: Bool) -> String? {
        let was = chosen(saved), now = chosen(picked)
        if isNew { return now }
        guard was != now else { return nil }
        return now ?? ""
    }
}
