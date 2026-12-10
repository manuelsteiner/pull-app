import Foundation

// Compile with ShotSample, ShotStopperCapture, ShotStopperRemote and WatchHoldContact.
@main
struct CheckShotCapture {
    static func sample(_ seq: Int, _ time: Int, _ weight: Int) -> StopperSample {
        let w = UInt16(bitPattern: Int16(weight))
        return StopperSample(Data([
            UInt8(truncatingIfNeeded: seq), UInt8(seq >> 8),
            UInt8(truncatingIfNeeded: time), UInt8(time >> 8),
            UInt8(truncatingIfNeeded: w), UInt8(w >> 8)
        ]))!
    }

    static func replay(_ range: ClosedRange<Int>, omitting: (Int) -> Bool = { _ in false }) -> StopperCapture {
        var capture = StopperCapture()
        capture.receive(.idle)
        capture.receive(.brewing)
        for t in range where !omitting(t) {
            let weight = t == 0 ? 1482 : min(357, max(0, (t - 60) * 2))
            capture.receive(sample(t, t, weight))
        }
        capture.receive(.stopped)
        capture.receive(StopperYield.measured(357))
        capture.receive(.completed)
        return capture
    }

    static func main() {
        var capture = replay(0...321)
        let shot = OwnedStopperShot.make(start: .now, duration: 294, target: 36, beanID: nil,
                                         manual: false, capture: capture, origin: .local)!
        precondition(shot.samples?.first == [1, 0])
        precondition(shot.samples?.count == 321 && shot.samplesTotal == 321 && shot.yieldDg == 357)
        precondition(!capture.isPartial)
        let trend = capture.doneTrend(duration: 294)!
        precondition(trend.weight.count == 80 && trend.flow.count == 80)
        precondition(trend.weight.first?.seconds == 0 && trend.weight.last?.seconds == 29.4)
        precondition(trend.weight.map(\.grams).max() == 35.7)
        precondition(trend.flow.map(\.grams).max()! > 1.9 && trend.flow.map(\.grams).max()! < 2.1)

        let gap = replay(0...321, omitting: { (100...110).contains($0) })
        precondition(gap.missingSamples == 11 && gap.samplesTotal == 321 && gap.weightSegments.count == 2)
        precondition(gap.doneTrend(duration: 294) == nil)
        precondition(replay(0...321, omitting: { $0 % 4 == 3 }).doneTrend(duration: 294) == nil)
        precondition(replay(0...321, omitting: { $0 % 10 == 5 }).doneTrend(duration: 294) != nil)
        let mid = replay(120...321)
        precondition(mid.samples.first?.timeDeciseconds == 120 && mid.samplesTotal == 202 && mid.isPartial)
        precondition(mid.doneTrend(duration: 294) == nil)
        precondition(replay(0...270).doneTrend(duration: 294) == nil)

        capture.receive(.brewing)
        capture.receive(sample(0, 0, 0))
        capture.receive(sample(1, 1, 1))
        capture.receive(sample(1, 1, 2))
        capture.receive(sample(0, 0, 1482))
        capture.receive(sample(2, 20, 2))
        precondition(capture.samplesTotal == 3 && capture.samples.count == 3)
        precondition(capture.weightSegments.count == 2)
        precondition(legacyTarePrefix([sample(0, 0, 1482).point, sample(1, 1, 0).point, sample(2, 2, 0).point]) == 1)
        precondition(legacyTarePrefix([sample(120, 120, 180).point, sample(121, 121, 184).point]) == 0)
        precondition(firstGoalCrossing([sample(1, 1, 30).point, sample(20, 20, 50).point], targetG: 4) == nil)

        let now = Date.now
        for area in ["name", "art", "dots", "footer"] {
            var touch = WatchHoldContact(at: now, allowsHold: true)
            precondition(touch.claimHold() && !touch.claimHold(), area)
            precondition(touch.end(at: now, translation: CGSize(width: 0, height: 0)) == .none)
        }
        var target = WatchHoldContact(at: now, allowsHold: false)
        precondition(!target.claimHold())
        precondition(target.end(at: now.addingTimeInterval(0.1), translation: CGSize(width: 0, height: 0)) == .tap)
        precondition(target.end(at: now.addingTimeInterval(0.9), translation: CGSize(width: 0, height: 0)) == .none)
        var swipe = WatchHoldContact(at: now, allowsHold: true)
        swipe.move(CGSize(width: 40, height: 5))
        precondition(!swipe.claimHold() && swipe.end(at: now, translation: CGSize(width: 40, height: 5)) == .swipe)
        var cancelled = WatchHoldContact(at: now, allowsHold: true)
        cancelled.invalidate()
        precondition(!cancelled.claimHold())
        print("Pass: 321/321 upload, yield, gap and tare handling, trend quality, hold contact arbitration")
    }
}
