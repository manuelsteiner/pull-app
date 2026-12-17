import Foundation

/// Espresso machines as gear (docs/api.md "Machines"): the order the lists
/// show them in, which ones a new shot may use, and which one a typed-in
/// shot starts with. Archived machines stay on the shots that used them but
/// are never offered for new ones.
enum PullMachineChoice {
    /// By name, then id: the settings list and the shot pickers.
    static func sorted<T>(_ list: [T], name: (T) -> String, id: (T) -> String) -> [T] {
        list.sorted {
            let order = name($0).localizedCaseInsensitiveCompare(name($1))
            return order == .orderedSame ? id($0) < id($1) : order == .orderedAscending
        }
    }

    /// A typed-in shot's machine before anyone picks: the machine of the
    /// most recent shot that has one, while it is still active; else the only
    /// active machine; else none. `recent` is newest first.
    static func defaultForNewShot(recentMachineIDs recent: [String?], active: [String]) -> String? {
        if let last = recent.lazy.compactMap({ $0 }).first, active.contains(last) { return last }
        return active.count == 1 ? active[0] : nil
    }

    /// What a shot's picker offers: the active machines, plus the shot's own
    /// even when it was archived since.
    static func offered<T>(_ list: [T], current: String?, id: (T) -> String, archived: (T) -> Bool) -> [T] {
        list.filter { !archived($0) || id($0) == current }
    }
}
