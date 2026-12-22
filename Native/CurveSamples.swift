import Foundation

/// The line under a shot's or a brew's curve, as Pull Web words it:
/// "1964 of 1966 samples", with " · 73 lost over Bluetooth" only when more
/// than 5 % went missing; "292 samples" without a total (or with one below
/// the count).
struct CurveSamples: Equatable, Sendable {
    /// "1964 of 1966 samples", "292 samples".
    let count: String
    /// "73 lost over Bluetooth": more than 5 % of the total missing.
    let lost: String?

    init(received: Int, total: Int?) {
        guard let total, total >= received else {
            count = "\(received) samples"
            lost = nil
            return
        }
        count = "\(received) of \(total) samples"
        let missing = total - received
        lost = missing * 20 > total ? "\(missing) lost over Bluetooth" : nil
    }
}
