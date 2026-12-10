import SwiftUI

/// Owns ready artwork requests across navigation and carousel view rebuilds.
@MainActor @Observable
final class ReadyBeanArtwork {
    static let shared = ReadyBeanArtwork()
    private var queue = ArtworkWorkQueue<BeanArtworkKey>(limit: 3)
    private var retryAfter: [BeanArtworkKey: ContinuousClock.Instant] = [:]
    private(set) var revision = 0

    func preload(_ keys: [BeanArtworkKey]) {
        let keys = Array(keys.prefix(32))
        let roster = Set(keys)
        queue.retain(roster)
        retryAfter = retryAfter.filter { roster.contains($0.key) && $0.value > .now }
        queue.enqueue(keys.filter(needsDownload))
        drain()
    }

    func prioritize(_ key: BeanArtworkKey) {
        guard needsDownload(key) else { return }
        queue.prioritize(key)
        drain()
    }

    func image(_ key: BeanArtworkKey) -> UIImage? {
        _ = revision
        return PullWebAPI.cachedThumbnail(origin: key.origin, path: key.path, cutout: key.cutout)
    }

    private func needsDownload(_ key: BeanArtworkKey) -> Bool {
        (retryAfter[key].map { $0 <= .now } ?? true) &&
            PullWebAPI.cachedThumbnail(origin: key.origin, path: key.path, cutout: key.cutout) == nil
    }

    private func drain() {
        while let key = queue.next() {
            Task {
                let artwork = try? await PullWebAPI.thumbnail(origin: key.origin, path: key.path, cutout: key.cutout)
                if artwork == nil { retryAfter[key] = .now.advanced(by: .seconds(30)) }
                queue.finish(key)
                revision &+= 1
                drain()
            }
        }
    }
}
