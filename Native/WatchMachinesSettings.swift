#if os(watchOS)
import SwiftUI

struct WatchMachinesSettings: View {
    let link: WatchPairingLink
    let canEdit: Bool
    @State private var machines: [WebMachine]?
    @State private var error: String?
    @State private var loading = false
    #if DEBUG
    @State private var snapshotOpen = false
    #endif

    var body: some View {
        List {
            if link.inbox.credential == nil {
                Text("Pair with Pull Web in Settings.")
            } else {
                if loading { ProgressView() }
                if let error { Text(error).font(.footnote) }
                if let machines {
                    if machines.isEmpty { Text("No machines configured.") }
                    ForEach(machines) { machine in
                        NavigationLink(machine.name) {
                            WatchMachineControls(link: link, machine: machine, canEdit: canEdit)
                        }
                    }
                }
                Button("Refresh machines") { Task { await load() } }.disabled(loading)
            }
        }
        .navigationTitle("Machine settings")
        .task(id: link.inbox.credential?.deviceID) {
            await load()
            #if DEBUG
            if BrewScreenSnapshot.machine, machines?.isEmpty == false { snapshotOpen = true }
            #endif
        }
        #if DEBUG
        .navigationDestination(isPresented: $snapshotOpen) {
            if let machine = machines?.first { WatchMachineControls(link: link, machine: machine, canEdit: canEdit) }
        }
        #endif
    }

    private func load() async {
        guard !loading, let credential = link.inbox.credential else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result: [WebMachine] = try await PullWebAPI.settingsValue(credential, path: ["machines"])
            if link.inbox.credential == credential, !Task.isCancelled { machines = result.filter { !$0.isArchived } }
        } catch {
            if !Task.isCancelled { self.error = await watchMachineError(error, link: link) }
        }
    }
}

private struct WatchMachineControls: View {
    @Environment(ShotStopperObserver.self) private var observer
    let link: WatchPairingLink
    let machine: WebMachine
    let canEdit: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var cloud: WebMachine.Cloud?
    @State private var target: Double?
    @State private var pending: Change?
    @State private var busy = false
    @State private var visible = false
    @State private var message: String?
    /// The control whose change is on its way (Change.key).
    @State private var sending: String?

    private enum Change {
        case power(Bool), steam(Bool), steamLevel(String), coffee(Double)

        var title: String {
            switch self {
            case .power(true): "Switch on"
            case .power(false): "Switch to standby"
            case .steam(true): "Switch steam on"
            case .steam(false): "Switch steam off"
            case .steamLevel(let level): "Set steam to \(machineText(level))"
            case .coffee(let value): "Set coffee to \(temperature(value))"
            }
        }

        /// Which control waits for the change, for its progress line.
        var key: String {
            switch self {
            case .power: "power"
            case .steam: "steam"
            case .steamLevel: "steam_level"
            case .coffee: "coffee"
            }
        }

        /// What the control's line says while the change is on its way.
        var pending: String {
            switch self {
            case .power(true), .steam(true): "Switching on…"
            case .power(false): "Switching to standby…"
            case .steam(false): "Switching off…"
            case .steamLevel, .coffee: "Sending…"
            }
        }

        var fields: [String: Any] {
            switch self {
            case .power(let on): ["power": on]
            case .steam(let on): ["steam": on]
            case .steamLevel(let level): ["steam_level": level]
            case .coffee(let value): ["coffee_target": value]
            }
        }

        func isSupported(by cloud: WebMachine.Cloud) -> Bool {
            return switch self {
            case .power(let on):
                cloud.status?.mode == (on ? "StandBy" : "BrewingMode") &&
                    cloud.status?.modes?.contains(on ? "BrewingMode" : "StandBy") == true
            case .steam(let on):
                cloud.steamBoiler?.canSwitch == true && cloud.steamBoiler?.enabled == !on
            case .steamLevel(let level):
                cloud.steamBoiler?.levels?.contains(level) == true && cloud.steamBoiler?.level != level
            case .coffee(let value):
                if let coffee = cloud.coffeeBoiler, let (range, step) = Self.temperatureLimits(coffee) {
                    range.contains(value) && abs(value / step - (value / step).rounded()) < 0.000001
                } else { false }
            }
        }

        func isConfirmed(by cloud: WebMachine.Cloud) -> Bool {
            guard cloud.isCurrent(at: .now) else { return false }
            return switch self {
            case .power(let on): cloud.status?.mode == (on ? "BrewingMode" : "StandBy")
            case .steam(let on): cloud.steamBoiler?.enabled == on
            case .steamLevel(let level): cloud.steamBoiler?.level == level
            case .coffee(let value): cloud.coffeeBoiler?.target.map { abs($0 - value) < 0.05 } == true
            }
        }

        static func temperatureLimits(_ boiler: WebMachine.Cloud.Coffee) -> (ClosedRange<Double>, Double)? {
            guard let lower = boiler.min, let upper = boiler.max, let step = boiler.step,
                  lower.isFinite, upper.isFinite, lower < upper, step.isFinite, step > 0 else { return nil }
            return (lower...upper, step)
        }
    }

    var body: some View {
        List {
            if let cloud {
                Section("Machine") {
                    if let boiler = cloud.coffeeBoiler, let current = boiler.target {
                        coffeeControls(boiler, current: current, cloud: cloud)
                    }
                    if let mode = cloud.status?.mode {
                        // Off is standby: the switch is the machine, the
                        // line under it what the machine reported.
                        toggle("Machine", isOn: mode == "BrewingMode", detail: machineText(mode == "BrewingMode" ? (cloud.coffeeBoiler?.status ?? mode) : mode),
                               change: .power(mode == "StandBy"), cloud: cloud)
                    }
                    if let steam = cloud.steamBoiler, let enabled = steam.enabled {
                        toggle("Steam boiler", isOn: enabled, detail: nil, change: .steam(!enabled), cloud: cloud)
                        if let level = steam.level, let levels = steam.levels, !levels.isEmpty {
                            Picker(selection: Binding(get: { level }, set: { picked in
                                if picked != level { pending = .steamLevel(picked) }
                            })) {
                                ForEach(levels, id: \.self) { Text(machineText($0)).tag($0) }
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Steam level")
                                    if sending == "steam_level" { progressLine(Change.steamLevel(level).pending) }
                                }
                            }
                            .disabled(busy || !canEdit || !Self.isIdle(cloud))
                        }
                    }

                }
            }
            Section("Pull Web cloud") {
                if busy { ProgressView() }
                if let message { Text(message).font(.footnote) }
                if let cloud {
                    LabeledContent("Connection", value: cloud.connected ? "Reported online" : "Offline")
                    if let status = cloud.status?.status { LabeledContent("Status", value: machineText(status)) }
                    if let at = cloud.at { LabeledContent("Last read") { Text(Date(timeIntervalSince1970: at), style: .relative) } }
                }
                if link.inbox.credential == nil {
                    Text("Pair with Pull Web again.")
                } else if machine.lmUsername == nil {
                    Text("Connect La Marzocco in Pull Web.")
                } else {
                    Button("Read machine") { Task { await perform() } }.disabled(busy)
                }
            }
            if let pre = machine.preExtraction, let mode = pre.mode, pre.error == nil {
                Section("Last reported pre-extraction") {
                    LabeledContent("Mode", value: machineText(mode))
                }
            }
            if machine.model.localizedCaseInsensitiveContains("Micra") {
                NavigationLink {
                    OwnedPullControls(observer: observer, credential: link.inbox.credential, cleaningMachineID: machine.id)
                        .navigationTitle("Cleaning")
                } label: { Label("Cleaning", image: "PullCleaning") }
            }
        }
        .navigationTitle(machine.name)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task {
            if machine.lmUsername != nil { await perform() }
            #if DEBUG
            // `-WatchMachineSnapshotSend`: as if "Switch on"/"Switch to standby"
            // was confirmed in the dialog, to watch the switch wait for the machine.
            if ProcessInfo.processInfo.arguments.contains("-WatchMachineSnapshotSend"), let mode = cloud?.status?.mode {
                try? await Task.sleep(for: .seconds(2))
                await perform(.power(mode == "StandBy"))
            }
            #endif
        }
        .confirmationDialog("Change \(machine.name)?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { change in
            Button(change.title) { Task { await perform(change) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This sends a command through Pull Web. Make sure the machine is idle.")
        }
    }

    private func coffeeControls(_ boiler: WebMachine.Cloud.Coffee, current: Double,
                                cloud: WebMachine.Cloud) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Coffee target").font(.footnote)
            if let target, let (range, step) = Change.temperatureLimits(boiler), range.contains(target) {
                HStack(spacing: 4) {
                    temperatureStep(-step, from: target, range: range, label: "Lower coffee target", symbol: "minus")
                    Text(temperature(target))
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Proposed target, \(temperature(target))")
                    temperatureStep(step, from: target, range: range, label: "Raise coffee target", symbol: "plus")
                }
                .disabled(busy || !canEdit || !Self.isIdle(cloud))
                if abs(target - current) >= 0.05 {
                    Text("Saved target \(temperature(current))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Apply target") { pending = .coffee(target) }
                        .font(.footnote.weight(.medium))
                        .disabled(busy || !canEdit || !Self.isIdle(cloud) || !Change.coffee(target).isSupported(by: cloud))
                }
            } else {
                Text(temperature(current))
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }

    private func temperatureStep(_ delta: Double, from current: Double, range: ClosedRange<Double>,
                                 label: String, symbol: String) -> some View {
        Button {
            target = current + delta
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(minWidth: 36, minHeight: 34)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .disabled(!range.contains(current + delta))
    }

    /// A machine setting as the watch's switch. It shows what the machine
    /// reported, never the tap: a tap asks first (the dialog below), the
    /// switch is disabled while the change is on its way, and a refusal
    /// leaves it where it was with the message under "Pull Web cloud".
    private func toggle(_ title: String, isOn: Bool, detail: String?, change: Change,
                        cloud: WebMachine.Cloud) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { if $0 != isOn { pending = change } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if sending == change.key {
                    progressLine(change.pending)
                } else if let detail {
                    Text(detail).font(.caption2).foregroundStyle(Palette.muted)
                }
            }
        }
        .disabled(busy || !canEdit || !Self.isIdle(cloud) || !change.isSupported(by: cloud))
    }

    private func progressLine(_ text: String) -> some View {
        HStack(spacing: 4) {
            ProgressView().frame(width: 14, height: 14)
            Text(text)
        }
        .font(.caption2)
        .foregroundStyle(Palette.muted)
    }

    private static func isIdle(_ cloud: WebMachine.Cloud) -> Bool {
        guard cloud.isCurrent(at: .now), let at = cloud.at,
              abs(Date().timeIntervalSince1970 - at) < 30, let status = cloud.status,
              ["PoweredOn", "StandBy"].contains(status.status ?? ""),
              (status.brewingSince ?? 0) <= 0 else { return false }
        if let cleaning = cloud.backflush?.status?.lowercased() {
            return ["idle", "ready", "off", "stopped", "completed", "notrunning"].contains(cleaning)
        }
        return true
    }

    private func perform(_ change: Change? = nil) async {
        guard !busy, let credential = link.inbox.credential, scenePhase == .active else { return }
        busy = true
        sending = change?.key
        message = nil
        defer { busy = false; sending = nil }
        do {
            let path = try PullWebAPI.machinePath(machine.id, "settings")
            let fresh: WebMachine.Cloud = try await PullWebAPI.settingsValue(
                credential, path: path, query: [.init(name: "fresh", value: "true")]
            )
            guard link.inbox.credential == credential, !Task.isCancelled else { return }
            cloud = fresh
            target = fresh.coffeeBoiler?.target
            guard let change else { return }
            guard scenePhase == .active, visible, canEdit, Self.isIdle(fresh), change.isSupported(by: fresh) else {
                message = "Change paused. Read the idle machine and try again."
                return
            }
            let response: WebMachine.Cloud = try await PullWebAPI.updateSettings(
                credential, path: path, method: "PUT", fields: change.fields
            )
            guard link.inbox.credential == credential, !Task.isCancelled else { return }
            cloud = response
            target = response.coffeeBoiler?.target
            message = change.isConfirmed(by: response) ? "Machine confirmed." : "Change unconfirmed. Read the machine again."
        } catch {
            if !Task.isCancelled {
                if change != nil { cloud = nil }
                message = await watchMachineError(error, link: link)
            }
        }
    }
}

private func temperature(_ value: Double) -> String {
    "\(value.formatted(.number.precision(.fractionLength(1)))) °C"
}

@MainActor private func watchMachineError(_ error: Error, link: WatchPairingLink) async -> String {
    if case PullWebError.status(401) = error {
        await link.inbox.checkPairing()
        link.publishState()
    }
    return (error as? WebMachineFailure)?.errorDescription ?? PullWebError.message(error)
}
#endif
