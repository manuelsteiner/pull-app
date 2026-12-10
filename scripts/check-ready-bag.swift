import Foundation

// Compile with Native/PullReadyTargetSlot.swift using swiftc -parse-as-library.
@main
struct CheckReadyBag {
    @MainActor
    static func main() async throws {
        var morphed: [String] = []
        var transition: Task<Void, Never>?
        for bean in ["Aster", "Beryl", "Cedar"] {
            transition?.cancel()
            let image = try await PullReadyBagTiming.waitForArtwork { bean }
            precondition(image == bean, "Cached page should display matching artwork")
            transition = Task { @MainActor in
                do { try await PullReadyBagTiming.waitForQuiet() } catch { return }
                morphed.append(bean)
            }
            try await Task.sleep(for: .milliseconds(180))
            precondition(morphed.isEmpty, "A transition fired during paging")
        }
        await transition?.value
        precondition(morphed == ["Cedar"], "Only the last settled page should morph")

        let availableAt = ContinuousClock.now.advanced(by: .milliseconds(100))
        let timely = try await PullReadyBagTiming.waitForArtwork {
            ContinuousClock.now >= availableAt ? "Beryl" : nil
        }
        precondition(timely == "Beryl")

        let lateAt = ContinuousClock.now.advanced(by: PullReadyBagTiming.deadline + .milliseconds(150))
        let late = try await PullReadyBagTiming.waitForArtwork {
            ContinuousClock.now >= lateAt ? "Stale page" : nil
        }
        precondition(late == nil, "Late artwork must leave grams visible")
        print("Ready bag replay passed: cached steps, final settle, timely and late artwork.")
    }
}
