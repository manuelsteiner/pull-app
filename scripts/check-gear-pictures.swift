import Foundation

// The drawings of brewers, machines, prep tools, grinders and kettles (GearPictures.swift):
// decoding with and without `picture` / `picture_shown`, `GET /pictures`,
// the fallback to the kind's plain drawing, what a save sends, and the
// form's drawing: `GET /pictures/match` decoded, its query encoded, and
// what's shown for automatic, picked, a failed match and an older server.
// swiftc -parse-as-library Native/GearPictures.swift Native/WebBean.swift Native/BrewCore.swift \
//   Native/BrewWebModels.swift Native/KettleModels.swift scripts/check-gear-pictures.swift -o /tmp/check-gear-pictures
@main
struct CheckGearPictures {
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try! decoder.decode(type, from: Data(json.utf8))
    }

    static func main() {
        // Records, new server.
        let brewer = decode(WebBrewer.self, """
        {"id":"b1","name":"Kalita 155","method":"pourover","method_label":"Pour-over","note":"","archived_at":null,
         "brews":3,"picture":null,"picture_shown":"wave"}
        """)
        precondition(brewer.picture == nil && brewer.pictureShown == "wave", "automatic: shown from the server")
        let picked = decode(WebBrewer.self, """
        {"id":"b2","name":"Mine","method":"pourover","picture":"chemex","picture_shown":"chemex"}
        """)
        precondition(picked.picture == "chemex" && picked.pictureShown == "chemex")
        let tool = decode(WebPrepTool.self, """
        {"id":"t1","name":"Spring tamper","setting":"","note":"","mode":"espresso","archived_at":null,"shots":4,
         "picture":null,"picture_shown":"tamper-spring"}
        """)
        precondition(tool.pictureShown == "tamper-spring")

        // Records, older server: no fields, no drawing.
        let old = decode(WebBrewer.self, #"{"id":"b3","name":"V60","method":"pourover"}"#)
        precondition(old.picture == nil && old.pictureShown == nil)
        let oldTool = decode(WebPrepTool.self, #"{"id":"t2","name":"WDT"}"#)
        precondition(oldTool.pictureShown == nil)
        let kettle = decode(WebKettle.self, """
        {"id":"k1","name":"Ours","kind":"stagg_ekg_pro","smart":true,"picture":null,"picture_shown":"stagg-ekg"}
        """)
        precondition(kettle.picture == nil && kettle.pictureShown == "stagg-ekg", "a smart kettle: drawn by its type")
        let oldKettle = decode(WebKettle.self, #"{"id":"k2","name":"Stovetop"}"#)
        precondition(oldKettle.picture == nil && oldKettle.pictureShown == nil, "older server: no drawing")
        precondition(GearPictureArt.asset(old.pictureShown, kind: .brewer, has: { _ in true }) == nil, "no field: nothing to draw")
        precondition(GearPictureArt.asset("", kind: .brewer, has: { _ in true }) == nil)

        // The choices.
        let list = decode(GearPictureList.self, """
        {"pictures":[{"key":"origami","kind":"brewer","label":"Origami"},{"key":"wave","kind":"brewer","label":"Kalita Wave"},
         {"key":"linea-micra","kind":"machine","label":"Linea Micra"},{"key":"tamper","kind":"prep","label":"Tamper"},
         {"key":"dripper","kind":"brewer","label":"Dripper"},{"key":"comandante","kind":"grinder","label":"Comandante"},
         {"key":"stagg-ekg","kind":"kettle","label":"Stagg EKG"}]}
        """)
        precondition(list.of(.brewer).map(\.key) == ["origami", "wave", "dripper"], "in the server's order, by kind")
        precondition(list.of(.machine).map(\.key) == ["linea-micra"] && list.of(.prep).map(\.key) == ["tamper"])
        precondition(list.label("wave", kind: .brewer) == "Kalita Wave")
        precondition(list.of(.grinder).map(\.key) == ["comandante"] && list.of(.kettle).map(\.key) == ["stagg-ekg"])
        let unknownKind = decode(GearPictureList.self, #"{"pictures":[{"key":"x","kind":"scale","label":"X"}]}"#)
        precondition(unknownKind.of(.brewer).isEmpty, "a kind this app doesn't know is left out")
        precondition(list.label("wave", kind: .prep) == nil && list.label(nil, kind: .brewer) == nil)

        // The art: its own, else the kind's plain one.
        let catalogue: Set<String> = ["Pictures/wave", "Pictures/dripper", "Pictures/machine", "Pictures/tools"]
        let has = { catalogue.contains($0) }
        precondition(GearPictureArt.asset("wave", kind: .brewer, has: has) == "Pictures/wave")
        precondition(GearPictureArt.asset("brand-new", kind: .brewer, has: has) == "Pictures/dripper", "unknown brewer: plain")
        precondition(GearPictureArt.asset("brand-new", kind: .machine, has: has) == "Pictures/machine")
        precondition(GearPictureArt.asset("brand-new", kind: .prep, has: has) == "Pictures/tools")
        precondition(GearPictureKind.brewer.plain == "dripper" && GearPictureKind.machine.plain == "machine"
                     && GearPictureKind.prep.plain == "tools" && GearPictureKind.grinder.plain == "grinder"
                     && GearPictureKind.kettle.plain == "kettle-stove")
        let more: Set<String> = ["Pictures/grinder", "Pictures/kettle-stove", "Pictures/stagg-ekg"]
        precondition(GearPictureArt.asset("brand-new", kind: .grinder, has: { more.contains($0) }) == "Pictures/grinder")
        precondition(GearPictureArt.asset("brand-new", kind: .kettle, has: { more.contains($0) }) == "Pictures/kettle-stove")
        precondition(GearPictureArt.asset("stagg-ekg", kind: .kettle, has: { more.contains($0) }) == "Pictures/stagg-ekg")

        // What a save sends: left out when unchanged, "" for automatic.
        precondition(GearPictureArt.chosen("") == nil && GearPictureArt.chosen(nil) == nil && GearPictureArt.chosen("v60") == "v60")
        precondition(GearPictureArt.field(saved: nil, picked: nil, isNew: false) == nil, "automatic stays: nothing sent")
        precondition(GearPictureArt.field(saved: "", picked: nil, isNew: false) == nil, "\"\" is automatic too")
        precondition(GearPictureArt.field(saved: nil, picked: "chemex", isNew: false) == "chemex")
        precondition(GearPictureArt.field(saved: "chemex", picked: "chemex", isNew: false) == nil)
        precondition(GearPictureArt.field(saved: "chemex", picked: "v60", isNew: false) == "v60")
        precondition(GearPictureArt.field(saved: "chemex", picked: nil, isNew: false) == "", "back to automatic")
        precondition(GearPictureArt.field(saved: nil, picked: nil, isNew: true) == nil, "new and automatic: left out")
        precondition(GearPictureArt.field(saved: nil, picked: "v60", isNew: true) == "v60")

        // GET /pictures/match.
        let niche = decode(GearPictureMatch.self, #"{"key":"niche","label":"Niche Zero"}"#)
        precondition(niche == GearPictureMatch(key: "niche", label: "Niche Zero"))
        let unlabelled = decode(GearPictureMatch.self, #"{"key":"grinder","label":null}"#)
        precondition(unlabelled.key == "grinder" && unlabelled.label == nil, "a null label decodes")

        // Its query: empty fields left out (kind and name always), the rest
        // percent-encoded, + and & and = and accents included.
        precondition(GearPictureMatch.query(kind: .grinder, name: "Niche Zero") == "kind=grinder&name=Niche%20Zero")
        precondition(GearPictureMatch.query(kind: .grinder, name: "") == "kind=grinder&name=")
        precondition(GearPictureMatch.query(kind: .brewer, name: "Mine", method: "aeropress")
                     == "kind=brewer&name=Mine&method=aeropress")
        precondition(GearPictureMatch.query(kind: .machine, name: "Kitchen", note: "", model: "Linea Micra")
                     == "kind=machine&name=Kitchen&model=Linea%20Micra")
        precondition(GearPictureMatch.query(kind: .kettle, name: "Hario Buono", type: "stagg_ekg_pro")
                     == "kind=kettle&name=Hario%20Buono&type=stagg_ekg_pro")
        precondition(GearPictureMatch.query(kind: .prep, name: "A&B + C=D", note: "puck screen")
                     == "kind=prep&name=A%26B%20%2B%20C%3DD&note=puck%20screen", "& + = escaped")
        precondition(GearPictureMatch.query(kind: .grinder, name: "Café Kärcher #1?/")
                     == "kind=grinder&name=Caf%C3%A9%20K%C3%A4rcher%20%231%3F%2F", "UTF-8 and reserved characters")
        precondition(GearPictureMatch.encode("a-b_c.d~e") == "a-b_c.d~e", "unreserved characters stay")
        // As a server decodes it (+ would read as a space; %2B is a plus).
        var parts = URLComponents()
        parts.percentEncodedQuery = GearPictureMatch.query(kind: .prep, name: "A&B + C=D", note: "Ölmühle")
        precondition(parts.queryItems?.first { $0.name == "name" }?.value == "A&B + C=D")
        precondition(parts.queryItems?.first { $0.name == "note" }?.value == "Ölmühle")

        // The form's drawing, a new record: the plain one until a match comes.
        var new = GearPictureDraft(kind: .grinder, saved: nil, shown: nil)
        precondition(new.picked == nil && new.shown == "grinder" && new.automatic == "grinder")
        precondition(new.spoken(list) == "Automatic", "no plain label in this list")
        new.apply(nil)
        precondition(new.shown == "grinder", "a failed match (or 404) keeps the plain drawing")
        new.apply(niche)
        precondition(new.shown == "niche" && new.automaticLabel(list) == "Niche Zero", "follows what's typed")
        precondition(new.spoken(list) == "Automatic, Niche Zero")
        new.apply(nil)
        precondition(new.shown == "niche" && new.automaticLabel(list) == "Niche Zero", "a failure keeps the last drawing")
        new.picked = "comandante"
        precondition(new.shown == "comandante" && new.spoken(list) == "Comandante", "a pick shows at once")
        new.apply(GearPictureMatch(key: "ek43", label: "EK43"))
        precondition(new.shown == "comandante", "typing doesn't move a pick")
        precondition(new.automatic == "ek43" && new.automaticLabel(list) == "EK43", "the Automatic tile still follows")
        precondition(GearPictureArt.field(saved: nil, picked: new.picked, isNew: true) == "comandante", "a new record sends its pick")
        new.picked = nil
        precondition(new.shown == "ek43" && new.spoken(list) == "Automatic, EK43", "back to Automatic: the current match")
        new.apply(unlabelled)
        precondition(new.automaticLabel(list) == nil, "an unlabelled match drops the old label")
        new.apply(GearPictureMatch(key: "comandante", label: nil))
        precondition(new.automaticLabel(list) == "Comandante", "else the list names it")
        new.apply(GearPictureMatch(key: "", label: nil))
        precondition(new.shown == "comandante", "an empty key is ignored")

        // A saved record: automatic starts from its picture_shown; a pick
        // leaves Automatic unknown (plain) until the first match.
        var savedAuto = GearPictureDraft(kind: .brewer, saved: nil, shown: "wave")
        precondition(savedAuto.shown == "wave" && savedAuto.spoken(list) == "Automatic, Kalita Wave")
        var savedPick = GearPictureDraft(kind: .brewer, saved: "origami", shown: "origami")
        precondition(savedPick.picked == "origami" && savedPick.shown == "origami" && savedPick.automatic == "dripper")
        precondition(savedPick.spoken(list) == "Origami")
        savedPick.apply(GearPictureMatch(key: "wave", label: "Kalita Wave"))
        precondition(savedPick.shown == "origami" && savedPick.automaticLabel(list) == "Kalita Wave")
        savedPick.picked = nil
        precondition(GearPictureArt.field(saved: "origami", picked: savedPick.picked, isNew: false) == "", "sent as \"\"")
        savedPick.saved(picture: nil, shown: "wave")
        precondition(savedPick.picked == nil && savedPick.shown == "wave" && savedPick.automaticLabel(list) == "Kalita Wave")
        savedAuto.saved(picture: "origami", shown: "origami")
        precondition(savedAuto.picked == "origami" && savedAuto.automatic == "wave", "a saved pick keeps the match")
        let blank = GearPictureDraft(kind: .kettle, saved: "", shown: "stagg-ekg")
        precondition(blank.picked == nil && blank.shown == "stagg-ekg", "\"\" saved is automatic")

        // An older server: no picture_shown, no GET /pictures: no drawing.
        precondition(!GearPictureArt.formHasDrawing(isNew: false, list: list, savedShown: nil), "old record: none")
        precondition(!GearPictureArt.formHasDrawing(isNew: true, list: nil, savedShown: nil), "no list: none on Add")
        precondition(GearPictureArt.formHasDrawing(isNew: true, list: list, savedShown: nil))
        precondition(GearPictureArt.formHasDrawing(isNew: false, list: nil, savedShown: "wave"), "saved: shown, no pencil yet")

        print("check-gear-pictures: ok")
    }
}
