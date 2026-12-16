import SwiftUI

enum PullReadyBagTiming {
    static let pageAnimation: Duration = .milliseconds(150)
    static let deadline: Duration = .milliseconds(350)
    static let hold: Duration = .milliseconds(800)
    static let morph: Duration = .milliseconds(400)

    @MainActor
    static func waitForArtwork<Image>(cached: () -> Image?) async throws -> Image? {
        let until = ContinuousClock.now.advanced(by: deadline)
        while ContinuousClock.now < until {
            try Task.checkCancellation()
            if let image = cached() { return image }
            try await Task.sleep(for: .milliseconds(25))
        }
        return nil
    }

    static func waitForQuiet() async throws {
        try await Task.sleep(for: hold)
        try Task.checkCancellation()
    }
}

struct PullReadyTargetSlot<Bag: View, Grams: View>: View {
    let showsBag: Bool
    @ViewBuilder let bag: () -> Bag
    @ViewBuilder let grams: () -> Grams

    var body: some View {
        ZStack {
            grams().scaleEffect(showsBag ? 0.9 : 1).opacity(showsBag ? 0 : 1)
            bag().padding(3).scaleEffect(showsBag ? 1 : 0.86).opacity(showsBag ? 1 : 0)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        #if os(watchOS)
        .frame(height: WatchReadyLayout.metrics.slotHeight)
        #else
        .frame(height: 126)
        #endif
        .contentShape(Rectangle())
    }
}
