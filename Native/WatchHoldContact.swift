#if os(watchOS) || os(macOS)
import Foundation

struct WatchHoldContact {
    enum Release { case swipe, tap, none }

    private let began: Date
    private let startsInHoldArea: Bool
    private var moved = false
    private var invalidated = false

    init(at date: Date, allowsHold: Bool) {
        began = date
        startsInHoldArea = allowsHold
    }

    var allowsHold: Bool { startsInHoldArea && !moved && !invalidated }

    mutating func move(_ translation: CGSize) {
        if hypot(translation.width, translation.height) > 10 { moved = true }
    }

    mutating func claimHold() -> Bool {
        guard allowsHold else { return false }
        invalidate()
        return true
    }

    mutating func invalidate() { invalidated = true }

    func end(at date: Date, translation: CGSize) -> Release {
        guard !invalidated else { return .none }
        let x = abs(translation.width)
        if x >= 28, x > abs(translation.height) * 1.5 { return .swipe }
        if !moved, hypot(x, translation.height) <= 10, date.timeIntervalSince(began) < 0.35 { return .tap }
        return .none
    }
}
#endif
