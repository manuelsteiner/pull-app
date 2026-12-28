#if os(iOS)
import SwiftUI

// Settings' Machines: managed gear like Brewers and Recipes
// (PullGearSettings.swift). The list, a page per machine with its details,
// Archive and Delete, and under it the machine's controls and care as before.

private func shotCount(_ n: Int) -> String { n == 1 ? "1 shot" : "\(n) shots" }

struct PullMachinesSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var machines: [WebMachine] = []
    @State private var loaded = false
    @State private var adding = false
    @State private var showArchived = false

    private var active: [WebMachine] {
        PullMachineChoice.sorted(machines.filter { !$0.isArchived }, name: \.name, id: \.id)
    }
    private var archived: [WebMachine] {
        PullMachineChoice.sorted(machines.filter(\.isArchived), name: \.name, id: \.id)
    }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: !loaded)
            if loaded {
                Section {
                    if active.isEmpty { Text("No machines yet.").foregroundStyle(Palette.muted) }
                    ForEach(active) { link($0) }
                } footer: {
                    Text("Each espresso shot records the machine it was pulled on.")
                }
                if !archived.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showArchived) {
                            ForEach(archived) { link($0) }
                        } label: {
                            Text("Archived (\(archived.count))")
                        }
                    }
                }
            }
        }
        .disabled(operation.busy)
        .navigationTitle("Machines")
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            Button("Add machine", systemImage: "plus") { adding = true }.disabled(!loaded)
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PullMachineEditor(library: library, session: session, machine: nil) { _ in
                    Task { await load() }
                }
            }
        }
    }

    private func link(_ machine: WebMachine) -> some View {
        NavigationLink {
            // The list reads again when it is back on screen (`.task`):
            // reloading now could take this row, and the page, away.
            PullMachineEditor(library: library, session: session, machine: machine) { _ in }
        } label: {
            GearPictureRow(shown: machine.pictureShown, kind: .machine, archived: machine.isArchived) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(machine.name)
                    let detail = [machine.model.isEmpty ? nil : machine.model, machine.shots.map(shotCount)].compactMap { $0 }
                    if !detail.isEmpty {
                        Text(detail.joined(separator: " · ")).font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
            }
        }
        .accessibilityIdentifier("machine-" + machine.id)
    }

    private func load() async {
        await operation.run(library, session: session) {
            try await PullWebAPI.settingsValue($0, path: ["machines"])
        } apply: { (list: [WebMachine]) in
            machines = list
            loaded = true
        }
    }
}

/// One machine: name, model, serial number and note, its shot count, Save,
/// Archive and Delete; then its controls and care, unchanged
/// (`PullMachineSettings`). Nil: a new machine, in a sheet.
struct PullMachineEditor: View {
    let library: PullWebLibrary
    let session: UUID
    let original: WebMachine?
    /// The saved machine, nil after a delete.
    let changed: (WebMachine?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = WebSettingsOperation()
    @State private var machine: WebMachine?
    @State private var name: String
    @State private var model: String
    @State private var serial: String
    @State private var note: String
    /// The drawing at the top: picked by hand, or Automatic following the model and name.
    @State private var drawing: GearPictureDraft
    /// The drawings to choose from; nil from an older server (no field).
    @State private var pictures: GearPictureList?
    @State private var choosingPicture = false
    @State private var confirmingDelete = false
    /// The button whose request runs ("save", "archive", "delete").
    @State private var running: String?
    /// The server refused the delete (shots use it): offer Archive.
    @State private var offeringArchive: String?

    init(library: PullWebLibrary, session: UUID, machine: WebMachine?, changed: @escaping (WebMachine?) -> Void) {
        self.library = library
        self.session = session
        self.original = machine
        self.changed = changed
        _machine = State(initialValue: machine)
        _name = State(initialValue: machine?.name ?? "")
        _model = State(initialValue: machine?.model ?? "")
        _serial = State(initialValue: machine?.serial ?? "")
        _note = State(initialValue: machine?.note ?? "")
        _drawing = State(initialValue: GearPictureDraft(kind: .machine, saved: machine?.picture, shown: machine?.pictureShown))
    }

    /// A drawing at the top: a saved machine from a server that has them, a
    /// new one once the drawings are read.
    private var hasDrawing: Bool { GearPictureArt.formHasDrawing(isNew: original == nil, list: pictures, savedShown: machine?.pictureShown) }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if hasDrawing {
                GearPictureEditHeader(draft: drawing, list: pictures, title: machine?.name ?? "New machine",
                                      subtitle: machine?.model, archived: machine?.isArchived == true) {
                    choosingPicture = true
                }
            }
            Section {
                PullFieldRow(title: "Name", text: $name, prompt: "Required")
                PullFieldRow(title: "Model", text: $model, prompt: "Optional")
                PullFieldRow(title: "Serial number", text: $serial, prompt: "Optional")
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                PullFieldRow(title: "Note", text: $note, prompt: "Optional")
            }
            if let machine {
                Section {
                    if let shots = machine.shots { LabeledContent("Shots", value: "\(shots)") }
                    if machine.isArchived { LabeledContent("Status", value: "Archived") }
                }
                Section {
                    Button(action: save) {
                        PullBusyLabel(busy: running == "save") { Label("Save", systemImage: "checkmark") }
                    }
                    .disabled(!valid || fields.isEmpty)
                }
                Section {
                    NavigationLink {
                        PullMachineSettings(library: library, session: session, machine: machine)
                    } label: {
                        Label("Controls and care", image: "PullMachine")
                    }
                    .accessibilityIdentifier("machine-controls-" + machine.id)
                } footer: {
                    Text("La Marzocco cloud controls, local Bluetooth, care history and cleaning.")
                }
                Section {
                    Button {
                        setArchived(!machine.isArchived)
                    } label: {
                        PullBusyLabel(busy: running == "archive") {
                            Label(machine.isArchived ? "Unarchive" : "Archive",
                                  systemImage: machine.isArchived ? "arrow.up.bin" : "archivebox")
                        }
                    }
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        PullBusyLabel(busy: running == "delete") { Label("Delete", systemImage: "trash") }
                    }
                    .disabled((machine.shots ?? 0) > 0)
                } footer: {
                    if let shots = machine.shots, shots > 0 {
                        Text("Used in \(shotCount(shots)), so it can’t be deleted. Archive it to stop offering it for new shots; its shots keep it.")
                    } else {
                        Text("Archived machines aren’t offered for new shots or hubs; old shots keep them.")
                    }
                }
            }
        }
        .disabled(operation.busy)
        .task {
            if let credential = library.credential { pictures = await PullWebAPI.pictures(credential) }
        }
        .gearPictureForm(draft: $drawing, list: pictures, choosing: $choosingPicture, credential: library.credential,
                         query: hasDrawing ? GearPictureMatch.query(kind: .machine, name: name, note: note, model: model) : nil)
        // With the drawing, its header names the machine (or says New machine).
        .gearFormTitle(original == nil ? "Add machine" : (hasDrawing ? "Machine" : (machine?.name ?? "Machine")),
                       hidden: original == nil && hasDrawing)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if original == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(operation.busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if operation.busy {
                        ProgressView()
                    } else {
                        Button("Add", action: save).disabled(!valid)
                    }
                }
            }
        }
        .interactiveDismissDisabled(operation.busy)
        .confirmationDialog("Delete \(machine?.name ?? "machine")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text("This can’t be undone.")
        }
        .alert("Archive instead?", isPresented: Binding(get: { offeringArchive != nil },
                                                        set: { if !$0 { offeringArchive = nil } })) {
            Button("Archive") { setArchived(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(offeringArchive ?? "")
        }
    }

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            [name, model, serial].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).count <= 60 } &&
            note.trimmingCharacters(in: .whitespacesAndNewlines).count <= 200
    }

    /// Everything for a new machine; for a saved one, what changed.
    private var fields: [String: Any] {
        var fields: [String: Any]
        if let machine {
            fields = [:]
            if name != machine.name { fields["name"] = name }
            if model != machine.model { fields["model"] = model }
            if serial != (machine.serial ?? "") { fields["serial"] = serial }
            if note != (machine.note ?? "") { fields["note"] = note }
        } else {
            fields = ["name": name, "model": model, "serial": serial, "note": note]
        }
        if let change = GearPictureArt.field(saved: machine?.picture, picked: drawing.picked, isNew: machine == nil) {
            fields["picture"] = change
        }
        return fields
    }

    private func save() { send(fields, notice: "Machine saved.", action: "save") }

    private func setArchived(_ archived: Bool) {
        send(["archived": archived], notice: archived ? "Machine archived." : "Machine unarchived.", action: "archive")
    }

    private func send(_ fields: [String: Any], notice: String, action: String) {
        guard !fields.isEmpty, !operation.busy else { return }
        let id = machine?.id
        Task {
            running = action
            defer { running = nil }
            await operation.run(library, session: session, notice: id == nil ? nil : notice) { credential in
                let saved: WebMachine = try await PullWebAPI.saveGear(credential, resource: "machines", id: id, fields: fields)
                if let id, saved.id != id { throw PullWebError.invalidResponse }
                return saved
            } apply: { saved in
                machine = saved
                name = saved.name
                model = saved.model
                serial = saved.serial ?? ""
                note = saved.note ?? ""
                drawing.saved(picture: saved.picture, shown: saved.pictureShown)
                changed(saved)
                if id == nil { dismiss() }
            }
        }
    }

    private func delete() {
        guard let machine, !operation.busy else { return }
        Task {
            running = "delete"
            defer { running = nil }
            var refused: String?
            await operation.run(library, session: session) { credential in
                do {
                    try await PullWebAPI.deleteGear(credential, resource: "machines", id: machine.id)
                    return true
                } catch let refusal as WebServerRefusal where refusal.status == 409 {
                    refused = refusal.message
                    return false
                } catch PullWebError.status(409) {
                    refused = "\(machine.name) is used by shots."
                    return false
                }
            } apply: { deleted in
                guard deleted else { return }
                changed(nil)
                dismiss()
            }
            if let refused { offeringArchive = refused }
        }
    }
}

struct PullMachineSettings: View {
    @Environment(ShotStopperObserver.self) private var observer
    @Environment(\.scenePhase) private var scenePhase
    let library: PullWebLibrary
    let session: UUID
    @State var machine: WebMachine
    @State private var cloud: WebMachine.Cloud?
    @State private var pre: WebMachine.PreExtraction?
    @State private var canUseReadback = false
    @State private var now = Date.now
    @State private var operation = WebSettingsOperation()
    @State private var confirmation: Command?
    @State private var scheduling = false
    /// Changes on their way to the machine, one at a time, in order.
    @State private var edits = MachineEdits<Change>()
    /// Ripens the number being tapped, 0.8 s after the last tap.
    @State private var timer: Task<Void, Never>?
    /// Sends what is due, one job after the other.
    @State private var pump: Task<Void, Never>?
    /// Read again (initial read, button, pull to refresh) is on its way.
    @State private var reading = false
    /// What the status rows said when a read or command started: they keep
    /// it until the result is in.
    @State private var held: Shown?

    private struct Shown {
        let connection: String
        let live: Bool
    }

    /// A change other than a number row: a switch, picker, confirmed
    /// command, or the pre-extraction mode.
    fileprivate enum Change {
        case command(Command)
        case pre([String: Any], key: String)

        var key: String {
            switch self {
            case let .command(command): command.key
            case let .pre(_, key): key
            }
        }
    }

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

    /// For the status rows only: while a read or command runs they say
    /// what they said before (controls stay disabled through `canChange`).
    private var shownLive: Bool { held?.live ?? canChange }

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
        // A number still waiting goes out at once.
        .onDisappear { sendNow() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { sendNow() }
        }
        .sheet(isPresented: $scheduling) {
            MachineScheduleForm(steamAvailable: cloud?.wakeUps?.steamSupported == true) { fields in
                issue(Command(title: "Add schedule", detail: "", method: "POST", path: ["wake-ups"], fields: fields,
                              key: "add-schedule"))
            }
        }
    }

    private var cloudStatus: some View {
        Section("La Marzocco cloud") {
            WebSettingsFeedback(operation: operation)
            if machine.lmUsername == nil {
                Text("Connect a La Marzocco account in Pull Web to use cloud controls.").foregroundStyle(Palette.muted)
            } else {
                LabeledContent("Connection", value: held?.connection ?? connection)
                if let cloud, cloud.connected, let status = cloud.status?.status {
                    LabeledContent(shownLive ? "Machine status" : "Last reported status", value: machineText(status))
                }
                if let at = cloud?.at {
                    LabeledContent("Last read") { Text(Date(timeIntervalSince1970: at), style: .relative) }
                }
                Button { Task { await read() } } label: {
                    PullBusyLabel(busy: reading, trailing: true) { Text("Read again") }
                }
                .disabled(operation.busy)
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
                numberRow("Coffee target", key: "coffee_target", value: target, lower: coffee.min, upper: coffee.max,
                          step: coffee.step, unit: "°C")
            }
            if let steam = cloud.steamBoiler {
                if let enabled = steam.enabled {
                    machineToggle("Steam boiler", key: "steam", isOn: enabled,
                                  detail: enabled && shownLive ? steam.status.map(machineText) : nil,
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
                        Button {
                            confirmation = Command(title: "Request cloud backflush",
                                                   detail: "At \(machine.name), fit the blind basket, add detergent, and keep the machine clear.",
                                                   method: "POST", path: ["backflush"], fields: nil,
                                                   notice: "La Marzocco accepted the cloud request. Check the machine for progress.",
                                                   key: "backflush")
                        } label: {
                            PullBusyLabel(busy: waiting("backflush")) { Text("Request cloud backflush") }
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
        return shownLive ? text : "Last reported: " + text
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
                if waiting(key) {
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
                    if waiting("steam_level") {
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
                        numberRow("Standby after", key: "smart_standby_minutes", value: Double(minutes),
                                  lower: standby.min.map(Double.init), upper: standby.max.map(Double.init),
                                  step: 1, unit: "min")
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
                                    Button(role: .destructive) {
                                        confirmation = Command(title: "Remove schedule",
                                                               detail: "Remove \(clock(schedule.onMinute))–\(clock(schedule.offMinute)) from \(machine.name).",
                                                               method: "DELETE", path: ["wake-ups", schedule.id], fields: nil,
                                                               key: "remove-" + schedule.id)
                                    } label: {
                                        PullBusyLabel(busy: waiting("remove-" + schedule.id)) { Text("Remove schedule") }
                                    }
                                    .disabled(!canChange)
                                }
                            }
                        }
                    }
                    Button { scheduling = true } label: {
                        PullBusyLabel(busy: waiting("add-schedule")) { Text("Add wake-up schedule") }
                    }
                    .disabled(!canChange)
                }
            }
        }
    }

    @ViewBuilder private var preExtraction: some View {
        if let pre, let mode = pre.mode {
            Section("Pre-extraction") {
                let fresh = pre.error == nil && pre.at.map { abs($0 - now.timeIntervalSince1970) < 300 } == true
                choice("Mode", key: "pre_mode", value: mode, options: fresh ? pre.modes ?? [] : []) {
                    updatePre(["mode": $0], key: "pre_mode")
                }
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
            numberRow(title, key: group + "." + key, value: value, lower: bounds[0], upper: bounds[1], step: step, unit: "s")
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

    @ViewBuilder private func choice(_ label: String, key: String, value: String, options: [String],
                                     select: @escaping (String) -> Void) -> some View {
        if options.isEmpty {
            LabeledContent(label, value: machineText(value))
        } else {
            Menu {
                ForEach(options, id: \.self) { option in
                    Button(machineText(option)) { select(option) }.disabled(option == value)
                }
            } label: {
                LabeledContent {
                    HStack(spacing: 6) {
                        if waiting(key) { ProgressView().controlSize(.mini) }
                        Text(machineText(value))
                    }
                } label: {
                    Text(label)
                }
            }
            .disabled(!canChange)
        }
    }

    /// Smart standby counts from power on or from the last brew: two
    /// choices, a segmented control.
    @ViewBuilder private func countFrom(_ after: String, options: [String]) -> some View {
        if options.count < 2 || options.count > 3 {
            choice("Count from", key: "smart_standby_after", value: after, options: options) {
                set(["smart_standby": ["after": $0]], key: "smart_standby_after")
            }
        } else {
            PullSegmentedRow {
                HStack(spacing: 6) {
                    Text("Count from")
                    if waiting("smart_standby_after") { ProgressView().controlSize(.mini) }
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

    /// A number on the machine, changed on the row: each tap shows at once
    /// and one command goes out 0.8 s after the last (`MachineEdits`).
    /// Without a usable range from the machine it is read only.
    @ViewBuilder private func numberRow(_ title: String, key: String, value: Double, lower: Double?, upper: Double?,
                                        step: Double?, unit: String) -> some View {
        let shown = edits.shown(key, confirmed: value)
        let text = shown.formatted(.number.precision(.fractionLength(0...2)))
        if let lower, let upper, let step, lower <= value, value <= upper, step > 0, upper > lower {
            PullStepperRow(title: title,
                           value: Binding(get: { shown }, set: { tap(key, value: $0, confirmed: value) }),
                           range: lower...upper, step: step, text: text, unit: unit,
                           busy: edits.isSending(key))
                .disabled(!canChange)
                .accessibilityIdentifier("machine-number-" + key)
        } else {
            LabeledContent(title, value: text + " " + unit)
        }
    }

    /// What the machine reports for a number row.
    private func confirmed(_ key: String) -> Double? {
        switch key {
        case "coffee_target": cloud?.coffeeBoiler?.target
        case "smart_standby_minutes": cloud?.smartStandby?.minutes.map(Double.init)
        case "prebrew.in": pre?.prebrew?.secondsIn
        case "prebrew.out": pre?.prebrew?.secondsOut
        case "preinfusion.out": pre?.preinfusion?.secondsOut
        default: nil
        }
    }

    /// Whether a control's change waits or is on its way (its spinner).
    private func waiting(_ key: String) -> Bool {
        for job in [edits.sending].compactMap({ $0 }) + edits.queue {
            if case let .other(change) = job, change.key == key { return true }
        }
        return false
    }

    private func tap(_ key: String, value: Double, confirmed: Double) {
        edits.tap(key, value: value, confirmed: confirmed, at: .now)
        arm()
        pumpQueue()
    }

    /// Leaving the page or the app: what waits goes out now.
    private func sendNow() {
        edits.flush()
        arm()
        pumpQueue()
    }

    private func arm() {
        timer?.cancel()
        timer = nil
        guard let due = edits.due else { return }
        timer = Task {
            try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            edits.ripen(at: due)
            pumpQueue()
        }
    }

    /// Sends what is due, one at a time. A read in progress holds it; the
    /// read picks it up when it is done.
    private func pumpQueue() {
        guard pump == nil, !operation.busy, !edits.queue.isEmpty else { return }
        pump = Task {
            // Finishes in the background too (leaving for the home screen).
            let background = UIApplication.shared.beginBackgroundTask(withName: "Machine setting")
            defer {
                UIApplication.shared.endBackgroundTask(background)
                pump = nil
            }
            while !operation.busy, let job = edits.start(confirmed: confirmed) {
                await send(job)
                edits.finished()
            }
        }
    }

    private func send(_ job: MachineEdits<Change>.Job) async {
        switch job {
        case let .number(key, value):
            switch key {
            case "coffee_target": await perform(settings(["coffee_target": value], key: key))
            case "smart_standby_minutes": await perform(settings(["smart_standby": ["minutes": Int(value.rounded())]], key: key))
            case "prebrew.in": await performPre(["prebrew": ["in": value]])
            case "prebrew.out": await performPre(["prebrew": ["out": value]])
            case "preinfusion.out": await performPre(["preinfusion": ["out": value]])
            default: break
            }
        case let .other(.command(command)): await perform(command)
        case let .other(.pre(fields, _)): await performPre(fields)
        }
    }

    private func read() async {
        guard !operation.busy, !reading, machine.lmUsername != nil else { return }
        reading = true
        held = Shown(connection: connection, live: canChange)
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
        held = nil
        reading = false
        pumpQueue()
    }

    private func settings(_ fields: [String: Any], key: String) -> Command {
        Command(title: "", detail: "", method: "PUT", path: ["settings"], fields: fields, key: key)
    }

    private func set(_ fields: [String: Any], key: String) {
        issue(settings(fields, key: key))
    }

    /// After whatever waits (a number row's value goes first).
    private func issue(_ command: Command) {
        edits.add(.command(command))
        arm()
        pumpQueue()
    }

    private func updatePre(_ fields: [String: Any], key: String) {
        edits.add(.pre(fields, key: key))
        arm()
        pumpQueue()
    }

    /// The guards apply when it goes out; a refused one is dropped and its
    /// row shows the machine's value again.
    private func perform(_ command: Command) async {
        guard canChange, cloud?.isCurrent(at: .now) == true else { return }
        if command.path == ["backflush"], let cloud, !canStartBackflush(cloud) { return }
        held = Shown(connection: connection, live: canChange)
        defer { held = nil }
        canUseReadback = false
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

    private func performPre(_ fields: [String: Any]) async {
        guard canChange, cloud?.isCurrent(at: .now) == true,
              let extraction = pre, extraction.error == nil,
              extraction.at.map({ abs($0 - Date.now.timeIntervalSince1970) < 300 }) == true else { return }
        held = Shown(connection: connection, live: canChange)
        defer { held = nil }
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
