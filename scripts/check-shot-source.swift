import Foundation

// Compile with Native/ShotSource.swift:
// swiftc -parse-as-library Native/ShotSource.swift scripts/check-shot-source.swift -o /tmp/check-shot-source
// Matches pull-web b7ccc52 (`source_label`, `ended_label` in shots/shot_id.rs).
@main
struct CheckShotSource {
    struct Device: Decodable {
        let id: String
        let name: String?
        let kind: String?
        let platform: String?
    }

    struct Shot: Decodable {
        let source: String?
        let ended: String?
        let device: Device?
    }

    /// The label for a shot as the phone API sends it.
    static func label(_ json: String) throws -> (source: String, ended: String?) {
        let shot = try JSONDecoder().decode(Shot.self, from: Data(json.utf8))
        let d = shot.device
        return (ShotSource.label(source: shot.source, deviceName: d?.name, kind: d?.kind, platform: d?.platform),
                ShotSource.ended(source: shot.source, ended: shot.ended))
    }

    static func expect(_ json: String, _ source: String, ended: String? = nil, _ why: String) throws {
        let got = try label(json)
        precondition(got.source == source, "\(why): got \"\(got.source)\", want \"\(source)\"")
        if let ended { precondition(got.ended == ended, "\(why): ended \"\(got.ended ?? "nil")\", want \"\(ended)\"") }
    }

    static func main() throws {
        // source "phone": platform, else the device name, else "Pull app".
        try expect(#"{"source": "phone", "ended": "auto", "device": {"id": "p1", "name": "Manuel's Watch", "kind": "phone", "platform": "watch"}}"#,
                   "Apple Watch", "A watch shot reads as its platform")
        try expect(#"{"source": "phone", "device": {"id": "p1", "name": "Phone", "kind": "phone", "platform": "iphone"}}"#,
                   "iPhone", "An iPhone shot")
        try expect(#"{"source": "phone", "device": {"id": "p1", "name": "Pad", "kind": "phone", "platform": "ipad"}}"#,
                   "iPad", "An iPad shot")
        try expect(#"{"source": "phone", "device": {"id": "p1", "name": "Old phone", "kind": "phone", "platform": null}}"#,
                   "Old phone", "An older pairing without a platform reads as its name")
        try expect(#"{"source": "phone", "device": {"id": "p1", "name": "  ", "kind": "phone", "platform": null}}"#,
                   "Pull app", "No platform and a blank name")
        try expect(#"{"source": "phone", "device": null}"#, "Pull app", "No device at all")

        // source "hub": the hub's name alone, "Hub" without one.
        try expect(#"{"source": "hub", "ended": "manual", "device": {"id": "h1", "name": "kitchen", "kind": "hub", "platform": null}}"#,
                   "kitchen", ended: "Hold to stop", "A hub shot reads as the hub's name")
        try expect(#"{"source": "hub", "device": {"id": "h1", "name": null, "kind": "hub", "platform": null}}"#,
                   "Hub", "A hub with no name")
        try expect(#"{"source": "hub", "device": {"id": "h1", "name": " \n", "kind": "hub", "platform": null}}"#,
                   "Hub", "A hub with a whitespace-only name")

        // source null from a hub (stopped_by "stopper" firmware): the hub's.
        try expect(#"{"source": null, "ended": "auto", "device": {"id": "h1", "name": "kitchen", "kind": "hub", "platform": null}}"#,
                   "kitchen", ended: "Automatic", "A hub shot with a null source is the hub's, not by hand")
        try expect(#"{"source": null, "ended": "auto", "device": {"id": "h1", "name": "", "kind": "hub", "platform": null}}"#,
                   "Hub", ended: "Automatic", "A hub with no name and a null source")

        // source "paddle": saved by the hub.
        try expect(#"{"source": "paddle", "ended": "manual", "device": {"id": "h1", "name": "kitchen", "kind": "hub", "platform": null}}"#,
                   "Paddle · saved by kitchen", ended: "Paddle", "A paddle shot")
        try expect(#"{"source": "paddle", "device": {"id": "h1", "name": null, "kind": "hub", "platform": null}}"#,
                   "Paddle", "A paddle shot from a hub with no name")

        // source null, no device: typed in on the web.
        try expect(#"{"source": null, "ended": "manual", "device": null}"#,
                   "By hand · on the web", ended: "By hand", "Typed in on the web")
        try expect(#"{"source": null, "ended": "manual"}"#, "By hand · on the web", "No device key")

        // source null, an app device: typed in in the app.
        try expect(#"{"source": null, "ended": "manual", "device": {"id": "p1", "name": "Phone", "kind": "phone", "platform": "iphone"}}"#,
                   "By hand · on iPhone", ended: "By hand", "Typed in on an iPhone")
        try expect(#"{"source": null, "device": {"id": "p1", "name": "Old phone", "kind": "phone", "platform": null}}"#,
                   "By hand · on Old phone", "Typed in on an older pairing")

        // No ended: no Ended line.
        precondition(ShotSource.ended(source: "hub", ended: nil) == nil)

        print("check-shot-source: all cases pass")
    }
}
