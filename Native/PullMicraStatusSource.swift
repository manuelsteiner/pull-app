import Foundation

extension WebMachine.Cloud {
    func isFreshForPull(at now: Date) -> Bool {
        guard connected, error == nil, let at else { return false }
        let age = now.timeIntervalSince1970 - at
        // The dashboard timestamp is rounded to seconds.
        return age >= -1 && age < PullTankReading.lifetime
    }

    func canWakeFromPull(at now: Date) -> Bool {
        guard isFreshForPull(at: now), let status, status.mode == "StandBy",
              status.status == "StandBy", status.modes?.contains("BrewingMode") == true,
              (status.brewingSince ?? 0) <= 0 else { return false }
        guard let cleaning = backflush?.status?.lowercased() else { return true }
        return ["idle", "ready", "off", "stopped", "completed", "notrunning"].contains(cleaning)
    }

    var pullStatus: PullMicraStatus? {
        PullMicraStatus.reported(mode: status?.mode, current: nil, target: coffeeBoiler?.target,
                                boilerStatus: coffeeBoiler?.status)
    }
}
