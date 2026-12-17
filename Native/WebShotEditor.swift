#if os(iOS)
import SwiftUI

struct WebShotEditor: View {
    let library: PullWebLibrary
    let shot: WebShot?
    let session: UUID
    /// The Add form's Espresso · Filter switch; nil when editing.
    var kind: Binding<PullMode>?
    let didSave: (WebShot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var beanID: String?
    @State private var dose: String
    @State private var yield: String
    @State private var duration = ""
    @State private var date = Date.now
    @State private var grind: String
    @State private var rating: Int?
    @State private var note: String
    @State private var grinderID: String?
    @State private var machineID: String?
    /// Nil until GET /machines answered: a new shot then leaves `machine_id`
    /// out and the hub picks.
    @State private var machines: [WebMachine]?
    /// Someone touched the Machine picker: the default no longer applies.
    @State private var machinePicked = false
    @State private var prep: [WebShot.Prep]
    @State private var boilerCurrent: String
    @State private var boilerTarget: String
    @State private var grinders: [WebSettingsRoster.Entry] = []
    @State private var tools: [WebSettingsRoster.Entry] = []
    @State private var equipmentError: String?
    @State private var equipmentReload = 0
    @State private var saving = false
    @State private var error: String?
    @State private var manualID = String((0..<15).compactMap { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement() })

    init(library: PullWebLibrary, shot: WebShot?, session: UUID, kind: Binding<PullMode>? = nil,
         didSave: @escaping (WebShot) -> Void) {
        self.library = library
        self.shot = shot
        self.session = session
        self.kind = kind
        self.didSave = didSave
        _beanID = State(initialValue: shot == nil ? "" : shot?.bean?.id)
        _dose = State(initialValue: shot?.doseDg.map(tenths) ?? "")
        _yield = State(initialValue: shot?.yieldDg.map(tenths) ?? "")
        _grind = State(initialValue: shot?.grind ?? "")
        _rating = State(initialValue: shot?.rating)
        _note = State(initialValue: shot?.note ?? "")
        _grinderID = State(initialValue: shot?.grinder?.id)
        _machineID = State(initialValue: shot?.machine?.id ?? shot?.machineId)
        _prep = State(initialValue: shot?.prep ?? [])
        _boilerCurrent = State(initialValue: Self.celsius(shot?.boiler?.current))
        _boilerTarget = State(initialValue: Self.celsius(shot?.boiler?.target))
    }

    private static func celsius(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return tenths(Int((value * 10).rounded()))
    }

    private var beans: [WebBean] { library.snapshot?.beans ?? [] }

    var body: some View {
        NavigationStack {
            PullForm {
                if let kind { WebRecordKindPicker(kind: kind) }
                if let error { Text(error).foregroundStyle(Palette.crema) }
                Section("Recipe") {
                    Picker("Bean", selection: $beanID) {
                        if shot == nil { Text("Choose a bean").tag(Optional("")) }
                        Text("No bean").tag(nil as String?)
                        if let current = shot?.bean?.id, !beans.contains(where: { $0.id == current }) {
                            Text(shot?.name ?? "Unknown bean").tag(Optional(current))
                        }
                        ForEach(beans) { bean in Text(bean.name).tag(Optional(bean.id)) }
                    }
                    numericField("Dose", unit: "g", text: $dose, identifier: "shot-edit-dose")
                    numericField("Yield", unit: "g", text: $yield, identifier: "shot-edit-yield")
                    PullFieldRow(title: "Grind", text: $grind, prompt: "Not set", identifier: "shot-edit-grind")
                    if shot != nil, beanID != shot?.bean?.id {
                        Text("Changing the bean may update the saved dose and grind.").font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                if shot == nil {
                    Section("Timing") {
                        numericField("Duration", unit: "s", text: $duration, identifier: "shot-add-duration")
                        DatePicker("Pulled at", selection: $date, in: ...Date.now)
                    }
                } else {
                    equipment
                }
                Section("Machine") {
                    machinePicker
                    numericField("Boiler", unit: "°C", text: $boilerCurrent, identifier: "shot-edit-boiler")
                    numericField("Boiler target", unit: "°C", text: $boilerTarget, identifier: "shot-edit-boiler-target")
                }
                Section("Tasting") {
                    PullDropRatingRow(rating: $rating)
                    TextField("Note", text: $note, prompt: Text("Tasting notes"), axis: .vertical)
                        .lineLimit(3...8).accessibilityIdentifier("shot-edit-note")
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(shot == nil ? "Add espresso" : "Edit shot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView().accessibilityLabel("Saving shot") }
                    else { Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!hasChanges) }
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .task(id: equipmentReload) { if shot != nil { await loadEquipment() } }
        .task { await loadMachines() }
        .onChange(of: beanID) { _, id in
            guard shot == nil, let bean = beans.first(where: { $0.id == id }) else { return }
            if dose.isEmpty { dose = bean.doseDg.map(tenths) ?? "" }
            if grind.isEmpty { grind = bean.lastGrind ?? "" }
        }
    }

    private func numericField(_ title: String, unit: String, text: Binding<String>, identifier: String) -> some View {
        PullFieldRow(title: title, text: text, prompt: "Not set", unit: unit, identifier: identifier)
            .keyboardType(.decimalPad)
    }

    /// Active machines by name; the shot's own stays offered even when
    /// archived. Hidden when the hub lists no machines and the shot has none.
    @ViewBuilder private var machinePicker: some View {
        let original = shot?.machine?.id ?? shot?.machineId
        let offered = PullMachineChoice.sorted(
            PullMachineChoice.offered(machines ?? [], current: original, id: \.id, archived: \.isArchived),
            name: \.name, id: \.id)
        if !offered.isEmpty || original != nil {
            Picker("Machine", selection: Binding(get: { machineID }, set: { machineID = $0; machinePicked = true })) {
                Text("No machine").tag(nil as String?)
                if let original, !offered.contains(where: { $0.id == original }) {
                    Text(shot?.machine?.name ?? "Unknown machine").tag(Optional(original))
                }
                ForEach(offered) { Text($0.name).tag(Optional($0.id)) }
            }
            .accessibilityIdentifier("shot-edit-machine")
        }
    }

    private func loadMachines() async {
        guard session == library.sessionID, let credential = library.credential,
              let list: [WebMachine] = try? await PullWebAPI.settingsValue(credential, path: ["machines"]),
              !Task.isCancelled, session == library.sessionID else { return }
        machines = list
        guard shot == nil, !machinePicked else { return }
        let recent = (library.snapshot?.shots ?? []).filter { !$0.isBrew }.sorted { $0.date > $1.date }
        machineID = PullMachineChoice.defaultForNewShot(
            recentMachineIDs: recent.map { $0.machine?.id ?? $0.machineId },
            active: list.filter { !$0.isArchived }.map(\.id))
    }

    private var equipment: some View {
        Section("Equipment") {
            Picker("Grinder", selection: $grinderID) {
                Text("No grinder").tag(nil as String?)
                if let original = shot?.grinder, !grinders.contains(where: { $0.id == original.id }) {
                    Text(original.name ?? "Unknown grinder").tag(Optional(original.id))
                }
                ForEach(grinders) { Text($0.name).tag(Optional($0.id)) }
            }
            ForEach(prep, id: \.toolId) { step in
                if let index = prep.firstIndex(where: { $0.toolId == step.toolId }) {
                    HStack(spacing: 10) {
                        Button("Remove", systemImage: "minus.circle") { prep.removeAll { $0.toolId == step.toolId } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(step.name ?? "tool")")
                        PullFieldRow(title: step.name ?? "Unknown tool", text: $prep[index].setting, prompt: "Setting")
                    }
                    .swipeActions {
                        if index > 0 {
                            Button("Move earlier") { prep.swapAt(index, index - 1) }.tint(Palette.crema)
                        }
                    }
                }
            }
            let available = tools.filter { tool in !prep.contains { $0.toolId == tool.id } }
            if !available.isEmpty {
                Menu("Add prep tool") {
                    ForEach(available) { tool in
                        Button(tool.name) {
                            prep.append(.init(toolId: tool.id, setting: tool.setting ?? "", name: tool.name))
                        }
                    }
                }
            }
            if let equipmentError {
                Text(equipmentError).font(.footnote).foregroundStyle(Palette.muted)
                Button("Retry equipment") { equipmentReload += 1 }
            }
        }
    }

    private func loadEquipment() async {
        guard session == library.sessionID, let credential = library.credential else { return }
        equipmentError = nil
        do {
            async let grinderList: WebSettingsRoster = PullWebAPI.settingsValue(credential, path: ["grinders"])
            async let toolList: WebSettingsRoster = PullWebAPI.settingsValue(credential, path: ["prep-tools"])
            let (g, t) = try await (grinderList, toolList)
            guard !Task.isCancelled, session == library.sessionID else { return }
            grinders = (g.grinders ?? []).filter { $0.archivedAt == nil || $0.id == shot?.grinder?.id }
            // Shot forms offer espresso and both; a tool the shot already
            // uses stays in its steps even when archived or filter-only.
            tools = (t.prepTools ?? []).filter { $0.archivedAt == nil && ($0.mode ?? "espresso") != "filter" }
        } catch {
            if !Task.isCancelled, session == library.sessionID { equipmentError = "Equipment could not be loaded." }
        }
    }

    private var hasChanges: Bool {
        guard let shot else { return beanID != "" && !duration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return beanID != shot.bean?.id || dose != (shot.doseDg.map(tenths) ?? "") ||
            yield != (shot.yieldDg.map(tenths) ?? "") || grind != (shot.grind ?? "") ||
            rating != shot.rating || note != (shot.note ?? "") || grinderID != shot.grinder?.id ||
            machineID != (shot.machine?.id ?? shot.machineId) || prep != (shot.prep ?? []) ||
            boilerCurrent != Self.celsius(shot.boiler?.current) || boilerTarget != Self.celsius(shot.boiler?.target)
    }

    /// Both parts from the form; nil when both are empty (clears the reading).
    private func boilerPatch() throws -> WebShotPatch.BoilerPatch? {
        let current = try recipeTenths(boilerCurrent, range: 0...1500, label: "Boiler")
        let target = try recipeTenths(boilerTarget, range: 0...1500, label: "Boiler target")
        guard current != nil || target != nil else { return nil }
        return .init(current: current.map { Double($0) / 10 }, target: target.map { Double($0) / 10 })
    }

    private func patch(_ shot: WebShot) throws -> WebShotPatch {
        var change = WebShotPatch()
        if beanID != shot.bean?.id { change.beanId = .some(beanID) }
        if rating != shot.rating { change.rating = .some(rating) }
        if grind != (shot.grind ?? "") { change.grind = grind }
        if note != (shot.note ?? "") { change.note = note }
        if dose != (shot.doseDg.map(tenths) ?? "") {
            change.doseDg = .some(try recipeTenths(dose, range: 0...400, label: "Dose"))
        }
        if yield != (shot.yieldDg.map(tenths) ?? "") {
            change.yieldDg = .some(try recipeTenths(yield, range: 1...10000, label: "Yield"))
        }
        if grinderID != shot.grinder?.id { change.grinderId = .some(grinderID) }
        if machineID != (shot.machine?.id ?? shot.machineId) { change.machineId = .some(machineID) }
        if prep != (shot.prep ?? []) { change.prep = prep.map { .init(toolId: $0.toolId, setting: $0.setting) } }
        if boilerCurrent != Self.celsius(shot.boiler?.current) || boilerTarget != Self.celsius(shot.boiler?.target) {
            change.boiler = .some(try boilerPatch())
        }
        return change
    }

    private func manualFields() throws -> [String: Any] {
        guard let time = try recipeTenths(duration, range: 1...6000, label: "Duration") else {
            throw RecipeInputError("Enter the shot duration.")
        }
        var fields: [String: Any] = [
            "id": manualID, "bean_id": beanID as Any? ?? NSNull(),
            "started_at": Int(date.timeIntervalSince1970), "duration_ds": time,
            "grind": grind, "note": note
        ]
        fields["dose_dg"] = try recipeTenths(dose, range: 1...1000, label: "Dose")
        fields["yield_dg"] = try recipeTenths(yield, range: 1...10000, label: "Yield")
        fields["rating"] = rating
        // Only once the machines are known: otherwise (or on an older hub)
        // the hub picks. An explicit "No machine" is sent as null.
        if let machines, !machines.isEmpty { fields["machine_id"] = machineID as Any? ?? NSNull() }
        if let boiler = try boilerPatch() {
            fields["boiler"] = ["current": boiler.current as Any? ?? NSNull(), "target": boiler.target as Any? ?? NSNull()]
        }
        return fields
    }

    private func save() {
        guard !saving else { return }
        guard grind.unicodeScalars.count <= 40, note.unicodeScalars.count <= 2000 else {
            error = grind.unicodeScalars.count > 40 ? "Grind can contain up to 40 characters." : "Note can contain up to 2,000 characters."
            return
        }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                let saved: WebShot
                if let shot {
                    let change = try patch(shot)
                    guard !change.isEmpty else { dismiss(); return }
                    saved = try await library.editShot(id: shot.id, patch: change, session: session)
                    didSave(saved)
                    if let requestedYield = change.yieldDg, saved.yieldDg != requestedYield {
                        error = "Pull Web did not save the requested yield."
                        return
                    }
                    dismiss()
                    return
                } else {
                    saved = try await library.addManualShot(id: manualID, fields: manualFields(), session: session)
                }
                didSave(saved)
                dismiss()
            } catch is CancellationError {
                dismiss()
            } catch let error as RecipeInputError {
                self.error = error.localizedDescription
            } catch PullWebError.status(404) where shot == nil, PullWebError.status(405) where shot == nil {
                error = "This Pull Web server does not support manual shot logging yet."
            } catch PullWebError.status(400) {
                error = "Pull Web rejected these values. Check the form and try again."
            } catch {
                self.error = PullWebError.message(error)
            }
        }
    }
}
#endif
