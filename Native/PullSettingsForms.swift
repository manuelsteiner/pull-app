#if os(iOS)
import SwiftUI

struct WebSettingsFeedback: View {
    let operation: WebSettingsOperation

    var body: some View {
        if operation.busy { ProgressView("Contacting Pull Web…") }
        if let message = operation.error {
            Text(message).font(.footnote).foregroundStyle(Palette.muted)
        }
        if let message = operation.notice {
            Label(message, systemImage: "checkmark").font(.footnote)
        }
    }
}

struct MachineNumberForm: View {
    let title: String
    @State var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let save: (Double) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PullForm {
                Stepper(value: $value, in: range, step: step) {
                    Text(value.formatted(.number.precision(.fractionLength(0...2))) + " " + unit)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save((value * 100).rounded() / 100); dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct MachineScheduleForm: View {
    let steamAvailable: Bool
    let save: ([String: Any]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var on = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: .now) ?? .now
    @State private var off = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now
    @State private var days: Set<String> = []
    @State private var steam = false

    private let week = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    var body: some View {
        NavigationStack {
            PullForm {
                Section("Machine local time") {
                    DatePicker("On", selection: $on, displayedComponents: .hourAndMinute)
                    DatePicker("Off", selection: $off, displayedComponents: .hourAndMinute)
                    if steamAvailable { Toggle("Steam boiler", isOn: $steam) }
                }
                Section("Days") {
                    ForEach(week, id: \.self) { day in
                        Toggle(day, isOn: Binding(get: { days.contains(day) }, set: {
                            if $0 { days.insert(day) } else { days.remove(day) }
                        }))
                    }
                }
            }
            .navigationTitle("Wake-up schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        save(["on_minute": minute(on), "off_minute": minute(off),
                              "steam": steamAvailable && steam, "days": week.filter(days.contains)])
                        dismiss()
                    }
                    .disabled(days.isEmpty || minute(on) == minute(off))
                }
            }
        }
    }

    private func minute(_ date: Date) -> Int {
        Calendar.current.component(.hour, from: date) * 60 + Calendar.current.component(.minute, from: date)
    }
}

struct MachineIdentityForm: View {
    let library: PullWebLibrary
    let session: UUID
    let machine: WebMachine
    let saved: (WebMachine) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = WebSettingsOperation()
    @State private var name: String
    @State private var model: String
    @State private var serial: String

    init(library: PullWebLibrary, session: UUID, machine: WebMachine, saved: @escaping (WebMachine) -> Void) {
        self.library = library
        self.session = session
        self.machine = machine
        self.saved = saved
        _name = State(initialValue: machine.name)
        _model = State(initialValue: machine.model)
        _serial = State(initialValue: machine.serial ?? "")
    }

    var body: some View {
        NavigationStack {
            PullForm {
                WebSettingsFeedback(operation: operation)
                PullFieldRow(title: "Name", text: $name, prompt: "Required")
                PullFieldRow(title: "Model", text: $model, prompt: "Optional")
                PullFieldRow(title: "Serial number", text: $serial, prompt: "Optional").textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
            .disabled(operation.busy)
            .navigationTitle("Machine details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(operation.busy) }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!valid || operation.busy) }
            }
        }
        .interactiveDismissDisabled(operation.busy)
    }

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            [name, model, serial].allSatisfy { $0.unicodeScalars.count <= 60 }
    }

    private func save() {
        var fields: [String: String] = [:]
        if name != machine.name { fields["name"] = name }
        if model != machine.model { fields["model"] = model }
        if serial != (machine.serial ?? "") { fields["serial"] = serial }
        guard !fields.isEmpty else { dismiss(); return }
        Task {
            await operation.run(library, session: session) {
                try await PullWebAPI.updateSettings($0, path: try PullWebAPI.machinePath(machine.id),
                                                    method: "PATCH", fields: fields)
            } apply: { machine in
                saved(machine)
                dismiss()
            }
        }
    }
}

struct PullMachineCare: View {
    let library: PullWebLibrary
    let session: UUID
    let machineID: String
    @State private var operation = WebSettingsOperation()
    @State private var care: WebCare?
    @State private var unit = "shots"
    @State private var water = ""
    @State private var detergent = ""
    @State private var kind = "backflush"
    @State private var note = ""
    @State private var logging = false

    private let kinds = ["backflush", "detergent", "flush", "water_filter", "gasket", "shower_screen", "descale", "other"]

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if let care {
                Section("Reminders") {
                    if let due = care.due.backflush { dueRow("Backflush", due) }
                    if let due = care.due.detergent { dueRow("Detergent backflush", due) }
                    PullSegmentedRow {
                        Text("Count by")
                    } control: {
                        Picker("Count by", selection: $unit) {
                            Text("Shots").tag("shots")
                            Text("Days").tag("days")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    PullFieldRow(title: "Backflush every", text: $water, prompt: "Off", unit: unit == "days" ? "days" : "shots")
                        .keyboardType(.numberPad)
                    PullFieldRow(title: "Detergent every", text: $detergent, prompt: "Off", unit: unit == "days" ? "days" : "shots")
                        .keyboardType(.numberPad)
                    Text("Leave an interval blank to turn its reminder off.").font(.footnote).foregroundStyle(Palette.muted)
                    Button("Save reminders", action: save).disabled(!validInterval(water) || !validInterval(detergent))
                }
                Section("Care history") {
                    if care.log?.isEmpty == true { Text("No care logged yet.").foregroundStyle(Palette.muted) }
                    ForEach(care.log ?? []) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(machineText(entry.kind))
                            Text(Date(timeIntervalSince1970: entry.at), format: .dateTime.month().day().hour().minute())
                                .font(.footnote).foregroundStyle(Palette.muted)
                            if let note = entry.note, !note.isEmpty { Text(note) }
                        }
                    }
                    Button("Log completed care") { logging = true }
                    if let url = webSettingsURL(library, path: "/settings/machines/" + machineID) {
                        Link("Edit care history in Pull Web", destination: url)
                    }
                }
            }
        }
        .disabled(operation.busy)
        .navigationTitle("Machine care")
        .task { await load() }
        .refreshable { await load() }
        .toolbar { Button("Refresh") { Task { await load() } }.disabled(operation.busy) }
        .sheet(isPresented: $logging) {
            NavigationStack {
                PullForm {
                    Picker("Care completed", selection: $kind) {
                        ForEach(kinds, id: \.self) { Text(machineText($0)).tag($0) }
                    }
                    Section("Note") {
                        TextField("Note", text: $note, prompt: Text("Optional"), axis: .vertical)
                    }
                }
                .navigationTitle("Log completed care")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { logging = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Log") { logging = false; logCare() }
                    }
                }
            }
        }
    }

    private func dueRow(_ title: String, _ state: WebCare.Interval) -> some View {
        LabeledContent(title, value: state.due ? "Due" : "In \(state.left) \(state.unit)")
    }

    private func validInterval(_ value: String) -> Bool { value.isEmpty || Int(value).map { (1...1000).contains($0) } == true }

    private func load() async {
        await operation.run(library, session: session) { try await careValue($0) } apply: { accept($0) }
    }

    private func careValue(_ credential: PullWebCredential) async throws -> WebCare {
        try await PullWebAPI.settingsValue(credential, path: try PullWebAPI.machinePath(machineID, "care"),
                                           query: [.init(name: "limit", value: "30")])
    }

    private func accept(_ result: WebCare) {
        care = result
        unit = result.unit
        water = result.backflushEvery.map(String.init) ?? ""
        detergent = result.detergentEvery.map(String.init) ?? ""
    }

    private func save() {
        guard validInterval(water), validInterval(detergent) else { return }
        let fields: [String: Any] = ["unit": unit, "backflush_every": Int(water).map { $0 as Any } ?? NSNull(),
                                     "detergent_every": Int(detergent).map { $0 as Any } ?? NSNull()]
        Task {
            await operation.run(library, session: session, notice: "Care reminders saved.") {
                let updated: WebCare = try await PullWebAPI.updateSettings(
                    $0, path: try PullWebAPI.machinePath(machineID, "care"), method: "PUT", fields: fields)
                return updated
            } apply: { result in
                let history = care?.log
                accept(WebCare(unit: result.unit, backflushEvery: result.backflushEvery,
                               detergentEvery: result.detergentEvery, due: result.due, log: history))
            }
        }
    }

    private func logCare() {
        struct Created: Decodable { let id: String }
        let fields = ["kind": kind, "note": note]
        Task {
            await operation.run(library, session: session, notice: "Care logged.") {
                let _: Created = try await PullWebAPI.updateSettings(
                    $0, path: try PullWebAPI.machinePath(machineID, "care"), method: "POST", fields: fields)
                // The record is already saved even if the follow-up read fails.
            } apply: { _ in note = "" }
            if operation.notice != nil { await load() }
        }
    }
}
#endif
