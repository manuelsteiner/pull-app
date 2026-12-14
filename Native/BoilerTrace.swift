import Foundation

/// Temporary: why a shot was or wasn't saved with the boiler. Appends to
/// Documents/boiler-trace.txt (copy it off with `devicectl device copy from
/// --domain-type appDataContainer`). Remove once the watch path is confirmed.
enum BoilerTrace {
    static func write(_ line: String) {
        guard let base = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return }
        let url = base.appendingPathComponent("boiler-trace.txt")
        let stamp = Date.now.formatted(.iso8601.time(includingFractionalSeconds: false))
        let data = Data("\(stamp) \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    static func age(_ date: Date?) -> String {
        date.map { String(format: "%.0fs", Date.now.timeIntervalSince($0)) } ?? "none"
    }
}
