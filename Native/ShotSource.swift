import Foundation

/// Where a shot came from and how it ended, worded as Pull Web's shot page
/// (`source_label` and `ended_label` in pull-web's shots/shot_id.rs).
enum ShotSource {
    /// "Apple Watch", "kitchen" (a hub by its name), "Paddle · saved by
    /// kitchen", "By hand · on the web". A hub shot without `source` (firmware
    /// that sends only `stopped_by` "stopper") is still the hub's.
    static func label(source: String?, deviceName: String?, kind: String?, platform: String?) -> String {
        let name = deviceName.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        let app = platformLabel(platform) ?? name
        switch source {
        case "phone": return app ?? "Pull app"
        case "hub": return name ?? "Hub"
        case nil where kind == "hub": return name ?? "Hub"
        case "paddle": return name.map { "Paddle · saved by \($0)" } ?? "Paddle"
        default: return app.map { "By hand · on \($0)" } ?? "By hand · on the web"
        }
    }

    /// "Automatic", "Paddle", "Hold to stop", "By hand"; nil without `ended`.
    static func ended(source: String?, ended: String?) -> String? {
        switch (ended, source) {
        case ("auto", _): "Automatic"
        case ("manual", "paddle"): "Paddle"
        case ("manual", "hub"): "Hold to stop"
        case ("manual", _): "By hand"
        default: nil
        }
    }

    static func platformLabel(_ platform: String?) -> String? {
        switch platform {
        case "iphone": "iPhone"
        case "ipad": "iPad"
        case "watch": "Apple Watch"
        default: nil
        }
    }
}
