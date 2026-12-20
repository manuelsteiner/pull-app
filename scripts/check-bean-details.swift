import Foundation

// Compile with Native/WebBean.swift:
// swiftc -parse-as-library Native/WebBean.swift scripts/check-bean-details.swift -o /tmp/check-bean-details
@main
struct CheckBeanDetails {
    static func decode(_ json: String) throws -> WebBean {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(WebBean.self, from: Data(json.utf8))
    }

    static func main() throws {
        // A server from before 12 Dec: none of the new keys.
        let old = try decode(#"{"id": "h7a2kq9x0m3b5c1", "name": "Hartume", "origin": "Ethiopia, natural"}"#)
        precondition(old.flavours.isEmpty && !old.isDecaf && old.rating == nil && old.price == nil)
        precondition(old.cupScore == nil && old.roastingTypeLabel == nil && old.originDetails.isEmpty)
        precondition(old.originLine == "Ethiopia, natural")
        precondition(old.ownOriginLine == "Ethiopia, natural", "An older server's origin is the stored line")
        precondition(old.priceLabel == nil && old.cupScoreLabel == nil)

        // Today's server, with every key (docs/api.md's example).
        let full = try decode("""
        {"id": "h7a2kq9x0m3b5c1", "name": "Hartume", "origin": "Ethiopia, natural", "origin_own": "",
         "country": "Ethiopia", "region": "Guji", "farm": "", "farmer": "", "variety": "Heirloom",
         "processing": "natural", "elevation": "1,900–2,100 m", "roasting_type": "omni",
         "decaffeinated": true, "rating": 4, "price": 14.9, "cup_score": 86.0, "shots": 0,
         "aromatics": ["Peach", "Jasmine", "Honey"]}
        """)
        precondition(full.flavours == ["Peach", "Jasmine", "Honey"])
        precondition(full.isDecaf && full.rating == 4 && full.roastingTypeLabel == "Omni")
        precondition(full.originDetails.map(\.label) == ["Country", "Region", "Variety", "Process", "Elevation"])
        precondition(full.ownOriginLine == "")
        precondition(full.tag == "New bag · Decaf")
        precondition(full.cupScoreLabel == "86 points", "\(full.cupScoreLabel ?? "nil")")
        let price = WebBean.priceText(14.9)
        precondition(full.priceLabel == "€" + price && price.hasSuffix("90"), price)

        // Nulls read as empty too.
        let nulls = try decode(#"{"id": "a", "name": "B", "origin": "", "aromatics": null, "roasting_type": null, "decaffeinated": null, "rating": null, "price": null, "cup_score": null, "shots": 3}"#)
        precondition(nulls.flavours.isEmpty && !nulls.isDecaf && nulls.tag == nil)

        // New: no shots and no brews, not finished (Pull Web, 18 Dec 2026).
        precondition(try! decode(#"{"id": "a", "name": "A", "shots": 0, "brews": 0}"#).isNewBag)
        precondition(try! decode(#"{"id": "a", "name": "A", "shots": 0}"#).isNewBag, "An older hub without brews")
        let brewed = try decode(#"{"id": "a", "name": "A", "shots": 0, "brews": 3, "decaffeinated": true}"#)
        precondition(!brewed.isNewBag && brewed.tag == "Decaf", "\(brewed.tag ?? "nil")")
        precondition(!(try! decode(#"{"id": "a", "name": "A", "shots": 0, "last_brewed_at": 1795150000}"#).isNewBag))
        precondition(!(try! decode(#"{"id": "a", "name": "A", "shots": 2, "brews": 0}"#).isNewBag))
        precondition(!(try! decode(#"{"id": "a", "name": "A", "shots": 0, "brews": 0, "archived_at": 1}"#).isNewBag))

        // The list's number: whole grams left, none without a size or when finished.
        precondition(try! decode(#"{"id": "a", "name": "A", "grams_left": 163.7, "target_g": 36}"#).gramsLeftLabel == "163 g")
        precondition(try! decode(#"{"id": "a", "name": "A", "grams_left": null, "target_g": 36}"#).gramsLeftLabel == nil)
        precondition(try! decode(#"{"id": "a", "name": "A", "grams_left": 80, "archived_at": 1}"#).gramsLeftLabel == nil)
        precondition(try! decode(#"{"id": "a", "name": "A", "grams_left": -4}"#).gramsLeftLabel == "0 g")
        // The label is the number only: no "left" (the fill bar says it).
        precondition(!(try! decode(#"{"id": "a", "name": "A", "grams_left": 163.7, "bag_g": 250}"#).gramsLeftLabel!.contains("left")))
        // The fill bar: grams left over the bag size, clamped 0…1; amber at 15 % or less.
        let fill = { (json: String) in try! decode(json) }
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": 125, "bag_g": 250}"#).bagFill == 0.5)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": 600, "bag_g": 500}"#).bagFill == 1)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": -4, "bag_g": 500}"#).bagFill == 0)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": null, "bag_g": 500}"#).bagFill == nil)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": 80, "bag_g": 500, "archived_at": 1}"#).bagFill == nil)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": 80, "bag_g": 0}"#).bagFill == nil)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": 75, "bag_g": 500}"#).bagIsLow)
        precondition(fill(#"{"id": "a", "name": "A", "grams_left": 38, "bag_g": 500}"#).bagIsLow)
        precondition(!fill(#"{"id": "a", "name": "A", "grams_left": 76, "bag_g": 500}"#).bagIsLow)
        precondition(!fill(#"{"id": "a", "name": "A", "grams_left": 76}"#).bagIsLow)

        // The bean page's figures (Pull Web, 20 Dec 2026): the last filter brew,
        // optional for older servers; Espresso for shots or an espresso-able roast.
        precondition(try! decode(#"{"id": "a", "name": "A"}"#).lastBrew == nil)
        precondition(try! decode(#"{"id": "a", "name": "A", "last_brew": null}"#).lastBrew == nil)
        let last = try decode(#"{"id": "a", "name": "A", "roasting_type": "filter", "shots": 0, "last_brew": {"id": "b", "at": 1795150000, "method": "pour_over", "brewer": "Origami", "dose_dg": 150, "water_dg": 2501, "grind": "24"}}"#)
        precondition(last.lastBrew == .init(id: "b", at: 1795150000, method: "pour_over", brewer: "Origami", doseDg: 150, waterDg: 2501, grind: "24"))
        precondition(!last.showsEspressoFigures, "A filter roast without shots has no Espresso figures")
        let bare = try decode(#"{"id": "a", "name": "A", "last_brew": {"id": "b", "at": 1, "method": "aeropress", "brewer": null, "dose_dg": null, "water_dg": null, "grind": ""}}"#)
        precondition(bare.lastBrew?.brewer == nil && bare.lastBrew?.doseDg == nil)
        precondition(try! decode(#"{"id": "a", "name": "A", "roasting_type": "filter", "shots": 2}"#).showsEspressoFigures)
        precondition(try! decode(#"{"id": "a", "name": "A", "roasting_type": "omni", "shots": 0}"#).showsEspressoFigures)
        precondition(try! decode(#"{"id": "a", "name": "A", "roasting_type": "espresso"}"#).showsEspressoFigures)
        precondition(try! decode(#"{"id": "a", "name": "A"}"#).showsEspressoFigures)

        // The origin line falls back to country and process.
        let fallback = try decode(#"{"id": "a", "name": "B", "origin": "", "country": "Kenya", "processing": "washed"}"#)
        precondition(fallback.originLine == "Kenya, washed")
        precondition(WebBean.originFallback(country: " ", processing: "natural") == "natural")
        precondition(WebBean.originFallback(country: "Peru", processing: nil) == "Peru")
        var draft = WebBeanDetailsDraft(fallback)
        precondition(draft.originOwn == "" && draft.originPlaceholder == "Kenya, washed")
        draft.processing = "natural"
        precondition(draft.originPlaceholder == "Kenya, natural", "The placeholder follows the fields")
        precondition(WebBean.scoreText(86) == "86" && WebBean.scoreText(86.5).count == 4)

        // A cached bean (camelCase keys) survives a round trip.
        let cached = try JSONDecoder().decode(WebBean.self, from: JSONEncoder().encode(full))
        precondition(cached.flavours == full.flavours && cached.cupScore == 86 && cached.isDecaf)

        // The token field: commas commit, the rest stays typed, return commits it.
        var notes = WebBeanDetailsDraft()
        notes.typeNote("Peach")
        precondition(notes.aromatics.isEmpty && notes.pendingNote == "Peach")
        notes.typeNote("Peach,")
        precondition(notes.aromatics == ["Peach"] && notes.pendingNote == "")
        notes.typeNote("  dark   chocolate , peach,Hon")
        precondition(notes.aromatics == ["Peach", "dark chocolate"], "\(notes.aromatics)")
        precondition(notes.pendingNote == "Hon")
        precondition(notes.allNotes == ["Peach", "dark chocolate", "Hon"])
        notes.typeNote("Honey", submit: true)
        precondition(notes.aromatics == ["Peach", "dark chocolate", "Honey"] && notes.pendingNote.isEmpty)
        notes.typeNote(",,", submit: true)
        precondition(notes.aromatics.count == 3, "Empty notes are dropped")
        notes.removeNote("dark chocolate")
        precondition(notes.aromatics == ["Peach", "Honey"])
        precondition(WebBeanDetailsDraft.split("Raspberry, Dark Chocolate,, Panela ") == ["Raspberry", "Dark Chocolate", "Panela"])

        // Clearing: "" for text and the origin line, null for the others, [] for notes.
        let before = WebBeanDetailsDraft(full)
        var cleared = before
        cleared.aromatics = []
        cleared.country = ""
        cleared.elevation = "  "
        cleared.originOwn = ""
        cleared.roastingType = ""
        cleared.decaffeinated = false
        cleared.rating = nil
        cleared.price = ""
        cleared.cupScore = " "
        let fields = try cleared.fields(changedFrom: before)
        precondition((fields["aromatics"] as? [String]) == [])
        precondition(fields["country"] as? String == "" && fields["elevation"] as? String == "")
        precondition(fields["origin"] == nil, "Unchanged: it was already following")
        for key in ["roasting_type", "rating", "price", "cup_score"] {
            precondition(fields[key] is NSNull, "\(key) should be null")
        }
        precondition(fields["decaffeinated"] as? Bool == false)
        precondition(try! before.fields(changedFrom: before).isEmpty, "Nothing changed, nothing sent")

        var own = before
        own.originOwn = "Guji highlands"
        precondition(try! own.fields(changedFrom: before)["origin"] as? String == "Guji highlands")
        var follow = own
        follow.originOwn = ""
        precondition(try! follow.fields(changedFrom: own)["origin"] as? String == "")

        var typed = before
        typed.typeNote("Bergamot")
        precondition(try! typed.fields(changedFrom: before)["aromatics"] as? [String] == ["Peach", "Jasmine", "Honey", "Bergamot"],
                     "A note still in the field is saved")

        // Limits, checked before sending.
        func rejects(_ change: (inout WebBeanDetailsDraft) -> Void) -> Bool {
            var draft = before
            change(&draft)
            return (try? draft.fields(changedFrom: before)) == nil
        }
        precondition(rejects { $0.aromatics = (1...13).map { "Note \($0)" } })
        precondition(rejects { $0.aromatics = [String(repeating: "a", count: 41)] })
        precondition(!rejects { $0.aromatics = (1...12).map { "Note \($0)" } })
        precondition(rejects { $0.country = String(repeating: "a", count: 81) })
        precondition(!rejects { $0.farmer = String(repeating: "a", count: 120) })
        precondition(rejects { $0.farmer = String(repeating: "a", count: 121) })
        precondition(rejects { $0.elevation = String(repeating: "1", count: 41) })
        precondition(rejects { $0.rating = 6 })
        precondition(rejects { $0.cupScore = "100.5" })
        precondition(rejects { $0.cupScore = "86.25" })
        precondition(rejects { $0.price = "12.345" })
        precondition(rejects { $0.price = "-1" })
        precondition(rejects { $0.price = "abc" })
        var numbers = before
        numbers.price = "23.9"
        numbers.cupScore = "88"
        let parsed = try numbers.fields(changedFrom: before)
        precondition(parsed["price"] as? Double == 23.9 && parsed["cup_score"] as? Double == 88)
        precondition(WebBeanDetailsDraft.decimal("23,90", places: 2, range: 0...1000) == 23.9)

        // What's left: the hub's line wins, "" hides the row, older hubs fall back.
        precondition(old.leftLine == nil)
        let left = try decode(#"{"id": "a", "name": "A", "grams_left": 112.4, "shots_left": 6, "brews_left": 7, "left_text": "112 g left · about 6 shots or 7 brews"}"#)
        precondition(left.leftLine == "112 g left · about 6 shots or 7 brews" && left.gramsLeft == 112.4 && left.brewsLeft == 7)
        precondition(try! decode(#"{"id": "a", "name": "A", "grams_left": null, "shots_left": null, "brews_left": null, "left_text": ""}"#).leftLine == nil)
        precondition(try! decode(#"{"id": "a", "name": "A", "grams_left": 124.0, "shots_left": 6}"#).leftLine == "124 g left")
        precondition(try! decode(#"{"id": "a", "name": "A", "shots_left": 8}"#).leftLine == "About 8 shots")
        // A bag as /api/v1/beans sends it since 16 Dec: the art survives the new keys and their nulls.
        let bag = try decode("""
        {"id": "83vi7be4qdzdir3", "name": "Strong", "target_g": 36, "dose_dg": 180, "bag_g": 500,
         "cover": {"id": "dgtgbxex1n0go6b", "url": "/files/dgtgbxex1n0go6b?v=9b726455f061"},
         "cutout": {"id": "x9cwp3kxu8vclkv", "url": "/files/x9cwp3kxu8vclkv?v=69383d0490ea"},
         "grams_left": null, "shots_left": null, "brews_left": null, "left_text": "", "last_shot_ds": null,
         "photos": [{"id": "dgtgbxex1n0go6b", "url": "/files/dgtgbxex1n0go6b?v=9b726455f061"}]}
        """)
        precondition(bag.artwork?.url == "/files/x9cwp3kxu8vclkv?v=69383d0490ea" && bag.artwork?.recordID == "x9cwp3kxu8vclkv")
        precondition(bag.cover?.url == "/files/dgtgbxex1n0go6b?v=9b726455f061" && bag.leftLine == nil)
        let counted = try decode(#"{"id": "a", "name": "A", "grams_left": 500, "shots_left": 27, "brews_left": 33, "left_text": "500 g left · about 27 shots or 33 brews", "cutout": {"id": "w3zftup54mh9nkr", "url": "/files/w3zftup54mh9nkr?v=122e62f72353"}}"#)
        precondition(counted.gramsLeft == 500 && counted.shotsLeft == 27 && counted.artwork?.recordID == "w3zftup54mh9nkr")

        // A finished bag's list line: what it made, singular for one.
        let finished = { (extra: String) in try! decode(#"{"id": "f", "name": "F", "archived_at": 1795150000"# + extra + "}").finishedLine }
        precondition(finished("") == "Finished")
        precondition(finished(#", "shots": 0, "brews": 0"#) == "Finished")
        precondition(finished(#", "shots": 12"#) == "Finished · 12 shots")
        precondition(finished(#", "shots": 0, "brews": 3"#) == "Finished · 3 brews")
        precondition(finished(#", "shots": 1, "brews": 1"#) == "Finished · 1 shot · 1 brew")
        precondition(finished(#", "shots": 12, "brews": 3"#) == "Finished · 12 shots · 3 brews")
        precondition(try! decode(#"{"id": "o", "name": "O", "shots": 4}"#).finishedLine == nil, "An open bag keeps its rest line")

        print("Bean details passed: old and new keys, origin fallback, clearing, flavour chips, limits, finished line.")
    }
}
