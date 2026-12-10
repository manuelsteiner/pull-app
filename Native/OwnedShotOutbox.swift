import Foundation
import Observation

@MainActor @Observable
final class OwnedShotOutbox {
    private struct Entry: Codable {
        let origin: URL
        let deviceID: String
        let shot: OwnedStopperShot?

        func matches(_ credential: PullWebCredential) -> Bool {
            origin == credential.origin && deviceID == credential.deviceID
        }
    }

    private struct CareEntry: Codable {
        let origin: URL
        let deviceID: String
        let run: OwnedCareRun
    }

    private(set) var careMessage: String?
    private var syncingCare = false
    enum ShotStatus: Equatable {
        case queued(retryNeeded: Bool)
        case saved(withoutCurve: Bool)
    }

    private var latestShot: (entry: Entry, status: ShotStatus)?
    private(set) var working = false
    #if os(iOS)
    private(set) var lastUpload: UploadReceipt?
    struct UploadReceipt: Equatable {
        let id = UUID()
        let origin: URL
        let deviceID: String
    }
    #endif

    func status(for shotID: String, credential: PullWebCredential) -> ShotStatus? {
        guard let latestShot, latestShot.entry.shot?.id == shotID,
              latestShot.entry.matches(credential) else { return nil }
        return latestShot.status
    }

    func enqueue(_ shot: OwnedStopperShot, credential: PullWebCredential) throws {
        let url = try directory().appendingPathComponent(shot.id).appendingPathExtension("json")
        let entry = Entry(origin: credential.origin, deviceID: credential.deviceID, shot: shot)
        try JSONEncoder().encode(entry).write(to: url, options: .atomic)
        latestShot = (entry, .queued(retryNeeded: false))
    }

    func flush(_ credential: PullWebCredential) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let paths = try FileManager.default.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil)
            for path in paths where path.pathExtension == "json" && !path.lastPathComponent.hasPrefix("care-") {
                try Task.checkCancellation()
                let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: path))
                guard entry.matches(credential), let shot = entry.shot else { continue }
                let withoutCurve = try await PullWebAPI.uploadOwnedShot(shot, credential: credential)
                if status(for: shot.id, credential: credential) != nil {
                    latestShot?.status = .saved(withoutCurve: withoutCurve)
                }
                try FileManager.default.removeItem(at: path)
                #if os(iOS)
                lastUpload = UploadReceipt(origin: credential.origin, deviceID: credential.deviceID)
                #endif
            }
        } catch {
            if !Task.isCancelled, let latestShot, latestShot.entry.matches(credential),
               case .queued = latestShot.status {
                self.latestShot?.status = .queued(retryNeeded: true)
            }
        }
    }

    func enqueue(_ run: OwnedCareRun, credential: PullWebCredential) throws {
        let url = try directory("OwnedCare").appendingPathComponent(run.id).appendingPathExtension("json")
        let entry = CareEntry(origin: credential.origin, deviceID: credential.deviceID, run: run)
        try JSONEncoder().encode(entry).write(to: url, options: .atomic)
        careMessage = "Cleaning run queued on this device."
    }

    func flushCare(_ credential: PullWebCredential) async {
        guard !syncingCare else { return }
        syncingCare = true
        defer { syncingCare = false }

        do {
            let paths = try FileManager.default.contentsOfDirectory(at: directory("OwnedCare"), includingPropertiesForKeys: nil)
            var saved = false
            var retry = false
            for path in paths where path.pathExtension == "json" {
                try Task.checkCancellation()
                do {
                    let entry = try JSONDecoder().decode(CareEntry.self, from: Data(contentsOf: path))
                    guard entry.origin == credential.origin, entry.deviceID == credential.deviceID else { continue }
                    try await PullWebAPI.uploadOwnedCare(entry.run, credential: credential)
                    try FileManager.default.removeItem(at: path)
                    saved = true
                } catch {
                    retry = true
                }
            }
            if retry { careMessage = "Cleaning run queued. Pull will try syncing again." }
            else if saved { careMessage = "Cleaning run saved to Pull Web." }
        } catch {
            if !Task.isCancelled { careMessage = "Cleaning run queued. Pull will try syncing again." }
        }
    }

    private func directory(_ name: String = "OwnedShots") throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let path = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }
}
