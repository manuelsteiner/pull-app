#if os(iOS)
import SwiftUI

/// A settings page's error and notice. While it loads, a page with nothing
/// to show yet (`empty`) gets a plain spinner; a page with content shows
/// progress in the row that waits (Read again, Save), so nothing moves.
struct WebSettingsFeedback: View {
    let operation: WebSettingsOperation
    var empty = false

    var body: some View {
        if operation.busy && empty {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
        }
        if let message = operation.error {
            Text(message).font(.footnote).foregroundStyle(Palette.muted)
        }
        if let message = operation.notice {
            Label(message, systemImage: "checkmark").font(.footnote)
        }
    }
}

/// A button's label with a mini spinner while what it started runs.
/// `trailing` puts it at the row's end (Read again).
struct PullBusyLabel<Label: View>: View {
    let busy: Bool
    var trailing = false
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: 8) {
            label
            if trailing { Spacer(minLength: 4) }
            if busy { ProgressView().controlSize(.mini) }
        }
    }
}

/// A number with a stepper on the row: title, value, muted unit, stepper
/// (the kettle's target and menu, the machine's numbers). At large text
/// sizes the value and stepper go under the title. VoiceOver reads one
/// element: the title, the value, and swipes up or down to adjust.
struct PullStepperRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// The value as shown ("–" when unknown).
    let text: String
    let unit: String
    /// What VoiceOver says for the value, if not the text and unit.
    var spoken: String?
    /// The value is on its way.
    var busy = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                trailing
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    trailing
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(spoken ?? text + " " + unit)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }

    private var trailing: some View {
        HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.mini) }
            Text(text).monospacedDigit().fixedSize()
            Text(unit).foregroundStyle(Palette.muted).fixedSize()
            Stepper(title, value: $value, in: range, step: step).labelsHidden().fixedSize()
        }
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
    /// What runs, for its button's spinner ("load", "save", "log").
    @State private var running: String?

    private let kinds = ["backflush", "detergent", "flush", "water_filter", "gasket", "shower_screen", "descale", "other"]

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: care == nil)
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
                    Button(action: save) {
                        PullBusyLabel(busy: running == "save") { Text("Save reminders") }
                    }
                    .disabled(!validInterval(water) || !validInterval(detergent))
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
                    Button { logging = true } label: {
                        PullBusyLabel(busy: running == "log") { Text("Log completed care") }
                    }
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
        .toolbar {
            if running == "load" && care != nil {
                ProgressView()
            } else {
                Button("Refresh") { Task { await load() } }.disabled(operation.busy)
            }
        }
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
        guard !operation.busy else { return }
        if running == nil { running = "load" }
        defer { if running == "load" { running = nil } }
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
        guard !operation.busy else { return }
        Task {
            running = "save"
            defer { running = nil }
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
        guard !operation.busy else { return }
        Task {
            running = "log"
            defer { running = nil }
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
