import Foundation

// The drawings of brewers, machines, prep tools, grinders and kettles (GearPictures.swift):
// decoding with and without `picture` / `picture_shown`, `GET /pictures`,
// the fallback to the kind's plain drawing, and what a save sends.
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

        print("check-gear-pictures: ok")
    }
}
