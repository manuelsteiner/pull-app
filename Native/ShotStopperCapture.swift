import Foundation

enum StopperStatus: UInt8 {
    case idle = 0, brewing, latched, stopped, completed

    init?(_ packet: Data) {
        guard packet.count == 1, let byte = packet.first else { return nil }
        self.init(rawValue: byte)
    }
}

struct StopperSample: Equatable {
    let sequence: UInt16
    let timeDeciseconds: UInt16
    let weightDecigrams: Int16

    init?(_ packet: Data) {
        let bytes = Array(packet)
        guard bytes.count == 6 else { return nil }
        sequence = Self.word(bytes[0], bytes[1])
        timeDeciseconds = Self.word(bytes[2], bytes[3])
        weightDecigrams = Int16(bitPattern: Self.word(bytes[4], bytes[5]))
    }

    var point: ShotSample {
        ShotSample(seconds: Double(timeDeciseconds) / 10, grams: Double(weightDecigrams) / 10)
    }

    static func word(_ low: UInt8, _ high: UInt8) -> UInt16 {
        UInt16(low) | (UInt16(high) << 8)
    }
}

enum StopperYield: Equatable {
    case measured(UInt16)
    case scaleUnavailable

    init?(_ packet: Data) {
        let bytes = Array(packet)
        guard bytes.count == 2 else { return nil }
        let value = StopperSample.word(bytes[0], bytes[1])
        self = value == .max ? .scaleUnavailable : .measured(value)
    }
}

struct StopperCapture {
    enum Phase: Equatable {
        case waitingForBaseline
        case ready
        case brewing
        case waitingForYield
        case complete
        case interrupted
    }

    private(set) var phase: Phase = .waitingForBaseline
    private(set) var samples: [StopperSample] = []
    private var lastPacket: StopperSample?
    private var droppedTare = false
    var samplesTotal: Int {
        guard let first = samples.first, let lastPacket else { return 0 }
        return Int(lastPacket.sequence) - Int(first.sequence) + 1
    }
    var missingSamples: Int { samplesTotal - samples.count }
    private(set) var finalYield: StopperYield?
    private var completionSeen = false
    private var pendingYield: StopperYield?

    var weightSegments: [[ShotSample]] {
        var segments: [[ShotSample]] = []
        var previous: StopperSample?
        for sample in samples {
            if let previous, sample.sequence - previous.sequence == 1,
               sample.timeDeciseconds - previous.timeDeciseconds <= 10, !segments.isEmpty {
                segments[segments.count - 1].append(sample.point)
            } else {
                segments.append([sample.point])
            }
            previous = sample
        }
        return segments
    }

    func doneTrend(duration: Int) -> ShotTrend? {
        guard duration > 0, samplesTotal > 0, missingSamples * 5 <= samplesTotal else { return nil }
        let points = samples.prefix { Int($0.timeDeciseconds) <= duration }
        guard points.count >= 20, let first = points.first, let last = points.last,
              first.timeDeciseconds <= 20, Int(last.timeDeciseconds) + 20 >= duration,
              !zip(points, points.dropFirst()).contains(where: {
                  $1.timeDeciseconds - $0.timeDeciseconds > 10
              }) else { return nil }
        return ShotTrend(points: points.map(\.point), end: Double(duration) / 10)
    }

    private var joinedInProgress = false

    mutating func joinInProgress(waitingForYield: Bool) {
        guard phase == .waitingForBaseline || phase == .ready else { return }
        joinedInProgress = phase == .waitingForBaseline
        phase = waitingForYield ? .waitingForYield : .brewing
    }

    var isCapturing: Bool { phase == .brewing || phase == .waitingForYield }

    var isPartial: Bool {
        phase == .interrupted || joinedInProgress || samples.isEmpty ||
            (samples.first.map { $0.sequence >= 5 || ($0.sequence > 0 && !droppedTare) } ?? false) ||
            missingSamples > 0 || finalYield == .scaleUnavailable
    }

    mutating func interrupt() {
        if phase == .brewing || phase == .waitingForYield {
            phase = .interrupted
        }
    }

    mutating func receive(_ status: StopperStatus) {
        switch status {
        case .idle:
            if phase == .waitingForBaseline { phase = .ready }
        case .brewing:
            guard phase == .ready || phase == .complete else { return }
            samples.removeAll(keepingCapacity: true)
            joinedInProgress = false
            lastPacket = nil
            droppedTare = false
            finalYield = nil
            pendingYield = nil
            completionSeen = false
            phase = .brewing
        case .latched:
            break
        case .stopped:
            if phase == .brewing { phase = .waitingForYield }
        case .completed:
            if phase == .waitingForBaseline {
                phase = .ready
            } else if phase == .brewing || phase == .waitingForYield {
                phase = .waitingForYield
                completionSeen = true
                completeIfPossible()
            }
        }
    }

    mutating func receive(_ sample: StopperSample) {
        guard phase == .brewing || phase == .waitingForYield else { return }
        if let previous = lastPacket {
            // FF12 owns the capture boundary. Ignore a late or reset FF1A
            // packet until a new capture starts.
            guard sample.sequence > previous.sequence,
                  sample.timeDeciseconds >= previous.timeDeciseconds else { return }
        }
        lastPacket = sample
        if samples.isEmpty, sample.sequence < 5, abs(Int(sample.weightDecigrams)) > 5 {
            droppedTare = true
            return
        }
        if samples.count < 3000 { samples.append(sample) }
    }

    mutating func receive(_ yield: StopperYield) {
        guard phase == .waitingForYield else { return }
        pendingYield = yield
        completeIfPossible()
    }

    private mutating func completeIfPossible() {
        guard completionSeen, let pendingYield else { return }
        finalYield = pendingYield
        phase = .complete
    }
}
