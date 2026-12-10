import Foundation

struct ShotTrend {
    let weight: [ShotSample]
    let flow: [ShotSample]

    init(points: [ShotSample], end: Double) {
        func at(_ time: Double) -> Double {
            guard let next = points.firstIndex(where: { $0.seconds > time }) else {
                return max(0, points.last?.grams ?? 0)
            }
            guard next > 0 else { return max(0, points[next].grams) }
            let a = points[next - 1]
            let b = points[next]
            return max(0, a.grams + (b.grams - a.grams) * (time - a.seconds) / (b.seconds - a.seconds))
        }
        let times = (0..<80).map { end * Double($0) / 79 }
        weight = times.map { ShotSample(seconds: $0, grams: at($0)) }
        let raw = times.map { time in
            let a = max(0, time - 1), b = min(end, time + 1)
            return max(0, (at(b) - at(a)) / (b - a))
        }
        flow = times.enumerated().map { index, time in
            let window = raw[max(0, index - 1)...min(raw.count - 1, index + 1)]
            return ShotSample(seconds: time, grams: window.reduce(0, +) / Double(window.count))
        }
    }
}

struct ShotSample {
    let seconds: Double
    let grams: Double
}

#if os(iOS) || os(macOS)
// Allow floating-point roundoff at exactly ten deciseconds.
let maximumChartGap = 1.000_001

func chartSegments<Value>(_ points: [Value], time: (Value) -> Double) -> [[Value]] {
    var segments: [[Value]] = []
    var previous: Double?
    for point in points {
        let t = time(point)
        if let previous, t - previous <= maximumChartGap, t >= previous {
            segments[segments.count - 1].append(point)
        } else {
            segments.append([point])
        }
        previous = t
    }
    return segments
}

/// Historical curves lack sequence numbers. Trim only a clear cup-height
/// reading at the start followed by two near-zero readings within 0.4 seconds.
func legacyTarePrefix(_ readings: [ShotSample?]) -> Int {
    guard let first = readings.first ?? nil, abs(first.grams) >= 20, first.seconds <= 0.1 else { return 0 }
    let count = readings.prefix { reading in
        guard let reading else { return false }
        return reading.seconds <= 0.4 && abs(reading.grams - first.grams) <= 1
    }.count
    guard readings.count >= count + 2, let tare = readings[count], let next = readings[count + 1],
          tare.seconds >= first.seconds, next.seconds > tare.seconds,
          next.seconds <= 0.4, abs(tare.grams) <= 0.5, abs(next.grams) <= 0.5 else { return 0 }
    return count
}

/// Keeps real readings in recorded order. Duplicate and reversed timestamps
/// cannot extend the usable time range of a comparison curve.
func comparisonWeight(_ readings: [ShotSample]) -> [ShotSample] {
    var usable: [ShotSample] = []
    for sample in readings where sample.seconds.isFinite && sample.seconds >= 0 && sample.grams.isFinite {
        if let last = usable.last, sample.seconds <= last.seconds { continue }
        usable.append(sample)
    }
    return usable.count >= 2 ? usable : []
}
/// A crossing is only known when consecutive readings bracket the goal.
func firstGoalCrossing(_ samples: [ShotSample?], targetG: Int?) -> Double? {
    guard let targetG, targetG > 0 else { return nil }
    let goal = Double(targetG)
    var previous: ShotSample?
    var latestTime = -Double.infinity
    for sample in samples {
        guard let sample, sample.seconds.isFinite, sample.seconds >= 0,
              sample.seconds > latestTime, sample.grams.isFinite else {
            previous = nil
            continue
        }
        if sample.grams >= goal {
            guard let previous, previous.grams < goal,
                  sample.seconds - previous.seconds <= maximumChartGap else { return nil }
            let fraction = (goal - previous.grams) / (sample.grams - previous.grams)
            return previous.seconds + fraction * (sample.seconds - previous.seconds)
        }
        latestTime = sample.seconds
        previous = sample
    }
    return nil
}
#endif
