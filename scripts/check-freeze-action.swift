import Foundation

// Compile with Native/WebBean.swift:
// swiftc -parse-as-library Native/WebBean.swift scripts/check-freeze-action.swift -o /tmp/check-freeze-action
@main
struct CheckFreezeAction {
    static func bag(_ freeze: String = "null", archived: String = "null") throws -> WebBean {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = #"{"id": "h7a2kq9x0m3b5c1", "name": "Hartume", "freeze": \#(freeze), "archived_at": \#(archived)}"#
        return try decoder.decode(WebBean.self, from: Data(json.utf8))
    }

    static func action(_ freeze: String = "null", archived: String = "null") -> WebBean.FreezeAction? {
        try! bag(freeze, archived: archived).freezeAction
    }

    static func iso(_ offset: Int) -> String {
        let day = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
        let p = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    static func main() throws {
        let today = WebBean.todayISO
        precondition(today == iso(0))

        // Never frozen: Freeze, from today, still frozen.
        let fresh = try bag()
        precondition(fresh.freezeAction == .freeze)
        let into = fresh.freezeFields(.freeze)?["freeze"] as? [String: Any]
        precondition(into?["from"] as? String == today && into?["until"] is NSNull)
        precondition(fresh.freezeFields(.thaw) == nil)

        // Frozen since a week ago, no thaw day: Thaw, keeping the day it went in.
        let frozen = try bag(#"{"from": "\#(iso(-7))", "until": null}"#)
        precondition(frozen.freezeAction == .thaw)
        let out = frozen.freezeFields(.thaw)?["freeze"] as? [String: Any]
        precondition(out?["from"] as? String == iso(-7) && out?["until"] as? String == today)
        precondition(frozen.freezeFields(.freeze) == nil, "Freezing again would drop the earlier days")

        // Frozen today: thawing today is allowed (until == from).
        precondition(action(#"{"from": "\#(today)", "until": null}"#) == .thaw)
        // A thaw day still to come: frozen now, so Thaw.
        precondition(action(#"{"from": "\#(iso(-3))", "until": "\#(iso(2))"}"#) == .thaw)
        // Thawed already (today or before): nothing.
        precondition(action(#"{"from": "\#(iso(-9))", "until": "\#(today)"}"#) == nil)
        precondition(action(#"{"from": "\#(iso(-9))", "until": "\#(iso(-2))"}"#) == nil)
        // A freeze in the future: nothing.
        precondition(action(#"{"from": "\#(iso(3))", "until": null}"#) == nil)
        // Finished bags: nothing, frozen or not.
        precondition(action(archived: "1765000000") == nil)
        precondition(action(#"{"from": "\#(iso(-7))", "until": null}"#, archived: "1765000000") == nil)

        print("freeze action: ok")
    }
}
