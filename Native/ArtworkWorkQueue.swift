/// A visible card can jump to the head of the queue, while existing downloads
/// finish and warm the cache for the next turn of the Crown.
struct ArtworkWorkQueue<Key: Hashable> {
    let limit: Int
    private(set) var pending: [Key] = []
    private(set) var active: Set<Key> = []

    mutating func enqueue(_ keys: [Key]) {
        var known = active.union(pending)
        pending.append(contentsOf: keys.filter { known.insert($0).inserted })
    }

    mutating func retain(_ keys: Set<Key>) {
        pending.removeAll { !keys.contains($0) }
    }

    mutating func prioritize(_ key: Key) {
        guard !active.contains(key) else { return }
        pending.removeAll { $0 == key }
        pending.insert(key, at: 0)
    }

    mutating func next() -> Key? {
        guard active.count < limit, !pending.isEmpty else { return nil }
        let key = pending.removeFirst()
        active.insert(key)
        return key
    }

    mutating func finish(_ key: Key) { active.remove(key) }
}
