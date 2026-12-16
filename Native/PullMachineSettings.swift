#if os(iOS)
import SwiftUI

struct PullMachinesSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var machines: [WebMachine]?

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if let machines {
                if machines.isEmpty { Text("No machines configured.").foregroundStyle(Palette.muted) }
                ForEach(machines) { machine in
                    NavigationLink {
                        PullMachineSettings(library: library, session: session, machine: machine)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(machine.name)
                            Text(machine.model).font(.footnote).foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityIdentifier("machine-" + machine.id)
                }
            }
            if let url = webSettingsURL(library, path: "/settings", fragment: "devices") {
                Link("Add or remove machines in Pull Web", destination: url)
            }
        }
        .navigationTitle("Machines")
        .task { await load() }
        .refreshable { await load() }
        .toolbar { Button("Refresh") { Task { await load() } }.disabled(operation.busy) }
    }

    private func load() async {
        await operation.run(library, session: session) {
            try await PullWebAPI.settingsValue($0, path: ["machines"])
        } apply: { machines = $0 }
    }
}

private struct PullMachineSettings: View {
    @Environment(ShotStopperObserver.self) private var observer
    let library: PullWebLibrary
    let session: UUID
    @State var machine: WebMachine
    @State private var cloud: WebMachine.Cloud?
    @State private var pre: WebMachine.PreExtraction?
    @State private var canUseReadback = false
    @State private var now = Date.now
    @State private var operation = WebSettingsOperation()
    @State private var confirmation: Command?
    @State private var numberEdit: NumberEdit?
    @State private var scheduling = false
    @State private var configuring = false
    /// The control whose command is on its way (Command.key).
    @State private var sending: String?

    fileprivate struct Command {
        let title: String
        let detail: String
        let method: String
        let path: [String]
        let fields: [String: Any]?
        var notice = "Machine confirmed the change."
        /// Which control waits for this command, for its progress line.
        var key = ""
    }

    private struct NumberEdit: Identifiable {
        let title: String
        let value: Double
        let range: ClosedRange<Double>
        let step: Double
        let unit: String
        let commit: (Double) -> Void
        var id: String { title }
    }

    /// The confirmation for one control, attached to that control so where
    /// it shows as a popover (iPad, and iPhone from iOS 26) it points at the
    /// switch or button that was tapped, not at the page. A switch row
    /// anchors on the switch at its trailing edge; a button on itself.
    private func confirms<Content: View>(_ key: String, atSwitch: Bool = true,
                                         @ViewBuilder _ content: () -> Content) -> some View {
        let presented = Binding(get: { confirmation?.key == key }, set: { if !$0 { confirmation = nil } })
        return content()
            .overlay(alignment: .trailing) {
                if atSwitch {
                    Color.clear.frame(width: 51, height: 31)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .modifier(MachineConfirmation(isPresented: presented, command: confirmation, issue: issue))
                }
            }
            .modifier(MachineConfirmation(isPresented: atSwitch ? .constant(false) : presented,
                                          command: confirmation, issue: issue))
    }

    private var canChange: Bool {
        !observer.controlExecution && canUseReadback && cloud?.isCurrent(at: now) == true && !operation.busy
    }

    var body: some View {
        PullForm {
            cloudStatus
            if let cloud {
                machineControls(cloud)
                scheduleControls(cloud)
                machineDetails(cloud)
            }
            Section("On this device") {
                NavigationLink("Local Bluetooth") {
                    PullMicraInspectionView(library: library, session: session, machine: machine)
                }
            }
            preExtraction
            Section("Care and configuration") {
                NavigationLink("Care history and reminders") {
                    PullMachineCare(library: library, session: session, machineID: machine.id)
                }
                Button("Edit machine details") { configuring = true }
                LabeledContent("Local BLE token", value: machine.hasBleToken ? "Configured" : "Not configured")
                if let url = webSettingsURL(library, path: "/settings/machines/" + machine.id) {
                    Link("Open machine in Pull Web", destination: url)
                }
            }
            if machine.model.localizedCaseInsensitiveContains("Micra") {
                NavigationLink {
                    OwnedPullControls(observer: observer, credential: library.credential, cleaningMachineID: machine.id)
                        .navigationTitle("Cleaning")
                } label: { Label("Cleaning", image: "PullCleaning") }
            }
        }
        .navigationTitle(machine.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cloud = machine.cloud
            pre = machine.preExtraction
            if machine.lmUsername != nil { await read() }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                now = .now
            }
        }
        .refreshable { await read() }
        .sheet(item: $numberEdit) { edit in
            MachineNumberForm(title: edit.title, value: edit.value, range: edit.range,
                              step: edit.step, unit: edit.unit, save: edit.commit)
        }
        .sheet(isPresented: $scheduling) {
            MachineScheduleForm(steamAvailable: cloud?.wakeUps?.steamSupported == true) { fields in
                issue(Command(title: "Add schedule", detail: "", method: "POST", path: ["wake-ups"], fields: fields))
            }
        }
        .sheet(isPresented: $configuring) {
            MachineIdentityForm(library: library, session: session, machine: machine) { machine = $0 }
        }
    }

    private var cloudStatus: some View {
        Section("La Marzocco cloud") {
            WebSettingsFeedback(operation: operation)
            if machine.lmUsername == nil {
                Text("Connect a La Marzocco account in Pull Web to use cloud controls.").foregroundStyle(Palette.muted)
            } else {
                LabeledContent("Connection", value: connection)
                if let cloud, cloud.connected, let status = cloud.status?.status {
                    LabeledContent(canChange ? "Machine status" : "Last reported status", value: machineText(status))
                }
                if let at = cloud?.at {
                    LabeledContent("Last read") { Text(Date(timeIntervalSince1970: at), style: .relative) }
                }
                Button("Read again") { Task { await read() } }.disabled(operation.busy)
            }
        }
    }

    private var connection: String {
        if let message = cloud?.error ?? pre?.error { return WebMachineFailure(error: message).localizedDescription }
        guard let cloud else { return "No report yet" }
        if !cloud.connected { return "Offline" }
        if !canUseReadback || !cloud.isCurrent(at: now) { return "Read required" }
        return "Connected"
    }

    @ViewBuilder private func machineControls(_ cloud: WebMachine.Cloud) -> some View {
        Section("Machine controls") {
            if let current = cloud.status?.mode {
                // "Off" is standby here, so the switch is the machine and the
                // line under it says what it is doing. The switch shows the
                // state the machine reported; a tap asks first, then waits.
                let switchable = ["BrewingMode", "StandBy"].contains(current) &&
                    cloud.status?.modes?.contains(current == "StandBy" ? "BrewingMode" : "StandBy") == true
                confirms("power") {
                    machineToggle("Machine", key: "power", isOn: current == "BrewingMode",
                                  detail: powerDetail(cloud), pending: current == "StandBy" ? "Switching on…" : "Switching to standby…",
                                  enabled: switchable) { on in
                        let title = on ? "Switch on" : "Switch to standby"
                        confirmation = Command(title: title, detail: "Send this command to \(machine.name).",
                                               method: "PUT", path: ["settings"], fields: ["power": on], key: "power")
                    }
                }
            }
            if let coffee = cloud.coffeeBoiler, let target = coffee.target {
                numberRow("Coffee target", value: target, lower: coffee.min, upper: coffee.max,
                          step: coffee.step, unit: "°C") { set(["coffee_target": $0], key: "coffee_target") }
            }
            if let steam = cloud.steamBoiler {
                if let enabled = steam.enabled {
                    machineToggle("Steam boiler", key: "steam", isOn: enabled,
                                  detail: enabled && canChange ? steam.status.map(machineText) : nil,
                                  pending: enabled ? "Switching off…" : "Switching on…",
                                  enabled: steam.canSwitch == true) { set(["steam": $0], key: "steam") }
                }
                if let level = steam.level {
                    steamLevel(level, options: steam.levels ?? [])
                }
            }
            if let plumb = cloud.plumbIn?.on {
                confirms("plumb_in") {
                    machineToggle("Plumb-in", key: "plumb_in", isOn: plumb, detail: nil,
                                  pending: plumb ? "Disabling…" : "Enabling…", enabled: true) { on in
                        confirmation = Command(title: on ? "Enable plumb-in" : "Disable plumb-in",
                                               detail: "Check \(machine.name)’s water supply before changing this setting.",
                                               method: "PUT", path: ["settings"], fields: ["plumb_in": on], key: "plumb_in")
                    }
                }
            }
            if let cleaning = cloud.backflush, let status = cleaning.status {
                LabeledContent("Backflush program", value: machineText(status))
                if cloud.status?.mode == "BrewingMode" {
                    confirms("backflush", atSwitch: false) {
                        Button("Request cloud backflush") {
                            confirmation = Command(title: "Request cloud backflush",
                                                   detail: "At \(machine.name), fit the blind basket, add detergent, and keep the machine clear.",
                                                   method: "POST", path: ["backflush"], fields: nil,
                                                   notice: "La Marzocco accepted the cloud request. Check the machine for progress.",
                                                   key: "backflush")
                        }
                        .disabled(!canChange || !canStartBackflush(cloud))
                    }
                }
            }
        }
    }

    /// What the machine is doing, under the Machine switch: "Standby",
    /// "Heating · ready around 07:42", "Ready", from the machine's mode and
    /// the coffee boiler's report (the boiler has no row of its own). From
    /// a stale reading it says so ("Last reported: Standby").
    private func powerDetail(_ cloud: WebMachine.Cloud) -> String {
        let text: String
        if cloud.status?.mode != "BrewingMode" {
            // The coffee boiler's own report only when it says more than
            // standby (it had its own row before, mostly repeating this).
            if let status = cloud.coffeeBoiler?.status,
               !["standby", "off"].contains(status.lowercased()) {
                text = "Standby · coffee boiler: " + machineText(status)
            } else {
                text = "Standby"
            }
        } else if let coffee = cloud.coffeeBoiler, let status = coffee.status, status != "Ready" {
            let heating = status.localizedCaseInsensitiveContains("heat") ? "Heating" : machineText(status)
            if let ready = coffee.readyAt, ready > now.timeIntervalSince1970 {
                text = heating + " · ready around " + Date(timeIntervalSince1970: ready).formatted(date: .omitted, time: .shortened)
            } else {
                text = heating == "Heating" ? "Heating…" : heating
            }
        } else if cloud.coffeeBoiler?.status == "Ready" {
            text = "Ready"
        } else {
            text = "On"
        }
        return canChange ? text : "Last reported: " + text
    }

    /// A setting on the machine as a switch. It shows what the machine last
    /// confirmed, never the tap: while the command is on its way the switch
    /// is disabled and the line under it says what it waits for; if the
    /// machine refuses, the switch stays where it was and the error shows
    /// at the top, as before.
    private func machineToggle(_ title: String, key: String, isOn: Bool, detail: String?, pending: String,
                               enabled: Bool, change: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { if $0 != isOn { change($0) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if sending == key {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(pending)
                    }
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                } else if let detail {
                    Text(detail).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }
        .disabled(!canChange || !enabled)
        .accessibilityIdentifier("machine-toggle-" + key)
    }

    /// Steam level: three levels, one segmented control (the HIG's control
    /// for a few mutually exclusive choices). Off is the Steam boiler
    /// switch above, because the machine keeps the level while the boiler
    /// is off and the two are separate commands.
    @ViewBuilder private func steamLevel(_ level: String, options: [String]) -> some View {
        if options.isEmpty {
            LabeledContent("Steam level", value: machineText(level))
        } else {
            PullSegmentedRow {
                HStack(spacing: 6) {
                    Text("Steam level")
                    if sending == "steam_level" {
                        ProgressView().controlSize(.mini)
                    }
                }
            } control: {
                Picker("Steam level", selection: Binding(get: { level }, set: { picked in
                    if picked != level { set(["steam_level": picked], key: "steam_level") }
                })) {
                    ForEach(options, id: \.self) { option in
                        Text(option.hasPrefix("Level") ? String(option.dropFirst(5)) : machineText(option))
                            .accessibilityLabel(machineText(option))
                            .tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!canChange)
            }
        }
    }

    private func canStartBackflush(_ cloud: WebMachine.Cloud) -> Bool {
        guard cloud.status?.status == "PoweredOn", cloud.status?.mode == "BrewingMode",
              (cloud.status?.brewingSince ?? 0) <= 0,
              let status = cloud.backflush?.status?.lowercased() else { return false }
        return ["idle", "ready", "off", "stopped", "completed", "notrunning"].contains(status)
    }

    @ViewBuilder private func scheduleControls(_ cloud: WebMachine.Cloud) -> some View {
        if cloud.smartStandby != nil || cloud.earlyStart != nil || cloud.wakeUps != nil {
            Section("Standby and schedules") {
                if let standby = cloud.smartStandby {
                    if let enabled = standby.enabled {
                        machineToggle("Smart standby", key: "smart_standby", isOn: enabled,
                                      detail: nil, pending: enabled ? "Switching off…" : "Switching on…",
                                      enabled: true) { set(["smart_standby": ["enabled": $0]], key: "smart_standby") }
                    }
                    if let minutes = standby.minutes {
                        numberRow("Standby after", value: Double(minutes), lower: standby.min.map(Double.init),
                                  upper: standby.max.map(Double.init), step: 1, unit: "min") {
                            set(["smart_standby": ["minutes": Int($0)]], key: "smart_standby_minutes")
                        }
                    }
                    if let after = standby.after {
                        countFrom(after, options: standby.afters ?? [])
                    }
                }
                if let early = cloud.earlyStart?.enabled {
                    machineToggle("Early start", key: "early_start", isOn: early, detail: nil,
                                  pending: early ? "Switching off…" : "Switching on…",
                                  enabled: true) { set(["early_start": $0], key: "early_start") }
                }
                if let wakeUps = cloud.wakeUps {
                    ForEach(wakeUps.schedules) { schedule in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(clock(schedule.onMinute))–\(clock(schedule.offMinute))")
                            Text((schedule.days ?? []).joined(separator: ", "))
                                .font(.footnote).foregroundStyle(Palette.muted)
                            if schedule.enabled == false { Text("Disabled").font(.footnote).foregroundStyle(Palette.muted) }
                            if schedule.steam == true { Text("Steam on").font(.footnote).foregroundStyle(Palette.muted) }
                            if validScheduleID(schedule.id) {
                                confirms("remove-" + schedule.id, atSwitch: false) {
                                    Button("Remove schedule", role: .destructive) {
                                        confirmation = Command(title: "Remove schedule",
                                                               detail: "Remove \(clock(schedule.onMinute))–\(clock(schedule.offMinute)) from \(machine.name).",
                                                               method: "DELETE", path: ["wake-ups", schedule.id], fields: nil,
                                                               key: "remove-" + schedule.id)
                                    }.disabled(!canChange)
                                }
                            }
                        }
                    }
                    Button("Add wake-up schedule") { scheduling = true }.disabled(!canChange)
                }
            }
        }
    }

    @ViewBuilder private var preExtraction: some View {
        if let pre, let mode = pre.mode {
            Section("Pre-extraction") {
                let fresh = pre.error == nil && pre.at.map { abs($0 - now.timeIntervalSince1970) < 300 } == true
                choice("Mode", value: mode, options: fresh ? pre.modes ?? [] : []) { updatePre(["mode": $0]) }
                if let step = pre.step, fresh {
                    if mode == "PreBrewing", let times = pre.prebrew, let limits = pre.limits?.prebrew {
                        preTime("Water on", value: times.secondsIn, bounds: limits.secondsIn, step: step, group: "prebrew", key: "in")
                        preTime("Pause", value: times.secondsOut, bounds: limits.secondsOut, step: step, group: "prebrew", key: "out")
                    } else if mode == "PreInfusion", let times = pre.preinfusion, let limits = pre.limits?.preinfusion {
                        preTime("Pre-infusion", value: times.secondsOut, bounds: limits.secondsOut, step: step, group: "preinfusion", key: "out")
                    }
                }
                if !fresh { Text("Read again to confirm available modes.").font(.footnote).foregroundStyle(Palette.muted) }
            }
        }
    }

    @ViewBuilder private func preTime(_ title: String, value: Double?, bounds: [Double]?, step: Double,
                                     group: String, key: String) -> some View {
        if let value, let bounds, bounds.count == 2 {
            numberRow(title, value: value, lower: bounds[0], upper: bounds[1], step: step, unit: "s") {
                updatePre([group: [key: $0]])
            }
        }
    }

    private func machineDetails(_ cloud: WebMachine.Cloud) -> some View {
        Section("Machine report") {
            if let rssi = cloud.wifiRssi { LabeledContent("Wi-Fi signal", value: "\(rssi) dBm") }
            if let auto = cloud.autoUpdate {
                // Read only: Pull Web can't change it, so the switch shows
                // the state and stays disabled.
                Toggle(isOn: .constant(auto)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatic updates")
                        Text("Set in the La Marzocco app").font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                .disabled(true)
            }
            if let count = cloud.counters?.coffees { LabeledContent("Coffees", value: count.formatted()) }
            if let count = cloud.counters?.flushes { LabeledContent("Flushes", value: count.formatted()) }
            if let at = cloud.status?.lastCoffeeAt, at > 0 {
                LabeledContent("Last coffee") { Text(Date(timeIntervalSince1970: at), format: .dateTime.month().day().hour().minute()) }
            }
            if let at = cloud.backflush?.lastStartedAt, at > 0 {
                LabeledContent("Last backflush") { Text(Date(timeIntervalSince1970: at), format: .dateTime.month().day().hour().minute()) }
            }
            if let at = cloud.detailsAt { LabeledContent("Details read") { Text(Date(timeIntervalSince1970: at), style: .relative) } }
            ForEach(Array((cloud.firmware ?? []).enumerated()), id: \.offset) { _, firmware in
                if let version = firmware.version { LabeledContent(firmware.part ?? "Firmware", value: version) }
            }
        }
    }

    @ViewBuilder private func choice(_ label: String, value: String, options: [String], select: @escaping (String) -> Void) -> some View {
        if options.isEmpty {
            LabeledContent(label, value: machineText(value))
        } else {
            Menu {
                ForEach(options, id: \.self) { option in
                    Button(machineText(option)) { select(option) }.disabled(option == value)
                }
            } label: {
                LabeledContent(label, value: machineText(value))
            }
            .disabled(!canChange)
        }
    }

    /// Smart standby counts from power on or from the last brew: two
    /// choices, a segmented control.
    @ViewBuilder private func countFrom(_ after: String, options: [String]) -> some View {
        if options.count < 2 || options.count > 3 {
            choice("Count from", value: after, options: options) {
                set(["smart_standby": ["after": $0]], key: "smart_standby_after")
            }
        } else {
            PullSegmentedRow {
                HStack(spacing: 6) {
                    Text("Count from")
                    if sending == "smart_standby_after" { ProgressView().controlSize(.mini) }
                }
            } control: {
                Picker("Count from", selection: Binding(get: { after }, set: { picked in
                    if picked != after { set(["smart_standby": ["after": picked]], key: "smart_standby_after") }
                })) {
                    ForEach(options, id: \.self) { Text(machineText($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!canChange)
            }
        }
    }

    @ViewBuilder private func numberRow(_ title: String, value: Double, lower: Double?, upper: Double?,
                                        step: Double?, unit: String, save: @escaping (Double) -> Void) -> some View {
        let display = value.formatted(.number.precision(.fractionLength(0...2))) + " " + unit
        if let lower, let upper, let step, lower <= value, value <= upper, step > 0, upper > lower {
            Button {
                numberEdit = NumberEdit(title: title, value: value, range: lower...upper, step: step, unit: unit, commit: save)
            } label: { LabeledContent(title, value: display) }
            .disabled(!canChange)
        } else {
            LabeledContent(title, value: display)
        }
    }

    private func read() async {
        guard !operation.busy, machine.lmUsername != nil else { return }
        canUseReadback = false
        await operation.run(library, session: session) { credential in
            let current: WebMachine.Cloud? = try await PullWebAPI.settingsValue(
                credential, path: try PullWebAPI.machinePath(machine.id, "settings"),
                query: [.init(name: "fresh", value: "true")])
            let extraction: WebMachine.PreExtraction? = try await PullWebAPI.settingsValue(
                credential, path: try PullWebAPI.machinePath(machine.id, "pre-extraction"))
            return (current, extraction)
        } apply: { result in
            cloud = result.0
            pre = result.1
            now = .now
            canUseReadback = true
        }
    }

    private func set(_ fields: [String: Any], key: String) {
        issue(Command(title: "", detail: "", method: "PUT", path: ["settings"], fields: fields, key: key))
    }

    private func issue(_ command: Command) {
        Task {
            guard canChange, cloud?.isCurrent(at: .now) == true else { return }
            if command.path == ["backflush"], let cloud, !canStartBackflush(cloud) { return }
            canUseReadback = false
            sending = command.key
            defer { sending = nil }
            await operation.run(library, session: session, notice: command.notice) { credential in
                let base = try PullWebAPI.machinePath(machine.id)
                let updated: WebMachine.Cloud? = try await PullWebAPI.updateSettings(
                    credential, path: base + command.path, method: command.method, fields: command.fields)
                guard let updated else { throw PullWebError.invalidResponse }
                return updated
            } apply: { updated in
                cloud = updated
                now = .now
                canUseReadback = command.path != ["backflush"]
            }
        }
    }

    private func updatePre(_ fields: [String: Any]) {
        Task {
            guard canChange, cloud?.isCurrent(at: .now) == true,
                  let extraction = pre, extraction.error == nil,
                  extraction.at.map({ abs($0 - Date.now.timeIntervalSince1970) < 300 }) == true else { return }
            canUseReadback = false
            await operation.run(library, session: session, notice: "Machine confirmed pre-extraction.") { credential in
                let updated: WebMachine.PreExtraction = try await PullWebAPI.updateSettings(
                    credential, path: try PullWebAPI.machinePath(machine.id, "pre-extraction"), method: "PUT", fields: fields)
                return updated
            } apply: { (updated: WebMachine.PreExtraction) in
                pre = updated
                now = .now
                canUseReadback = true
            }
        }
    }

    private func clock(_ minute: Int?) -> String {
        guard let minute, (0..<1440).contains(minute) else { return "—" }
        return String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private func validScheduleID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 120 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

/// The confirmation dialog of one machine control (see `confirms`).
private struct MachineConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let command: PullMachineSettings.Command?
    let issue: (PullMachineSettings.Command) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(command?.title ?? "", isPresented: $isPresented,
                                   titleVisibility: .visible, presenting: command) { action in
            Button(action.title) { issue(action) }
        } message: { action in
            Text(action.detail)
        }
    }
}
#endif
