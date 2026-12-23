#if os(iOS)
import SwiftUI

// Settings' Kettles, next to Machines (Pull Web's settings/kettles): what
// heats a filter brew's water. A plain kettle is a name; a smart one (the
// Fellow Stagg EKG Pro) also has an address, and its page shows it live and
// sets it, as the Micra's does. Everything goes through pull-web.

private func brewCount(_ n: Int) -> String { n == 1 ? "1 brew" : "\(n) brews" }

private func kettlesChanged() { NotificationCenter.default.post(name: .pullGearChanged, object: nil) }

/// A name with the default's small filled star after it (Pull Web marks
/// the default kettle and grinder so), read as "Default".
struct PullDefaultName: View {
    let name: String
    let isDefault: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text(name)
            if isDefault {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .accessibilityLabel("Default")
            }
        }
    }
}

struct PullKettlesSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var kettles: [WebKettle] = []
    @State private var loaded = false
    @State private var adding = false
    @State private var showArchived = false

    private var active: [WebKettle] { sorted(kettles.filter { $0.archivedAt == nil }) }
    private var archived: [WebKettle] { sorted(kettles.filter { $0.archivedAt != nil }) }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if loaded {
                Section {
                    if active.isEmpty { Text("No kettles yet.").foregroundStyle(Palette.muted) }
                    ForEach(active) { link($0) }
                } footer: {
                    Text("Every filter brew can say which kettle heated its water. A smart kettle also shows its temperature on the brew screen, takes the recipe’s temperature, and heats when you tap Heat.")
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
        .navigationTitle("Kettles")
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            Button("Add kettle", systemImage: "plus") { adding = true }.disabled(!loaded)
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PullKettleForm(library: library, session: session, kettle: nil) { _ in
                    Task { await load() }
                }
            }
        }
    }

    /// The default first, then by name.
    private func sorted(_ list: [WebKettle]) -> [WebKettle] {
        list.sorted {
            if $0.isDefault != $1.isDefault { return $0.isDefault }
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private func link(_ kettle: WebKettle) -> some View {
        NavigationLink {
            // The list reads again when it is back on screen (`.task`).
            PullKettlePage(library: library, session: session, kettle: kettle)
        } label: {
            GearPictureRow(shown: kettle.pictureShown, kind: .kettle, archived: kettle.archivedAt != nil) {
                VStack(alignment: .leading, spacing: 4) {
                    PullDefaultName(name: kettle.name, isDefault: kettle.isDefault)
                    let detail = [kettle.typeLabel, kettle.brews.map(brewCount)]
                        .compactMap { $0 }
                    Text(detail.joined(separator: " · ")).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }
        .accessibilityIdentifier("kettle-" + kettle.id)
    }

    private func load() async {
        await operation.run(library, session: session) { try await PullWebAPI.kettles($0) } apply: { list in
            kettles = list
            loaded = true
        }
    }
}

/// One kettle, as a detail page: a smart one live first (status, water,
/// target, Heat or Switch off), its temperature and its own menu settings,
/// then the kettle's details. Edit, Make default, Archive and Delete sit in
/// the toolbar, as on a bean's page.
struct PullKettlePage: View {
    let library: PullWebLibrary
    let session: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var operation = WebSettingsOperation()
    @State private var kettle: WebKettle
    @State private var editing = false
    @State private var confirmingDelete = false
    /// The server refused the delete (a brew uses it): offer Archive.
    @State private var offeringArchive: String?
    /// Live: the status (polled while the page shows), the target.
    @State private var link = BrewKettle()
    @State private var target: Double?
    @State private var confirmingPower: Bool?
    /// The kettle's menu as read, and as edited here.
    @State private var settings: WebKettleSettings?
    @State private var edited: WebKettleSettings?
    @State private var savingSettings = false
    @State private var settingsError: String?
    @State private var settingsNotice: String?

    init(library: PullWebLibrary, session: UUID, kettle: WebKettle) {
        self.library = library
        self.session = session
        _kettle = State(initialValue: kettle)
    }

    /// Shown live: a smart kettle that isn't archived.
    private var live: Bool { kettle.isSmart && kettle.archivedAt == nil }
    private var status: WebKettleStatus? { link.status(for: live ? kettle.id : nil) }
    private var offline: Bool { status?.isOffline ?? true }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            GearPictureHeader(shown: kettle.pictureShown, kind: .kettle, title: kettle.name,
                              subtitle: kettle.typeLabel, archived: kettle.archivedAt != nil)
            if live {
                liveStatus
                temperature
                menuSettings
            }
            details
        }
        .disabled(operation.busy)
        .navigationTitle(kettle.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The title with the default's star.
            ToolbarItem(placement: .principal) {
                PullDefaultName(name: kettle.name, isDefault: kettle.isDefault)
                    .font(.headline).lineLimit(1)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Edit", systemImage: "pencil") { editing = true }
                if kettle.archivedAt == nil {
                    if kettle.isDefault {
                        Button("Remove as default", systemImage: "star.slash") {
                            send(["default": false], notice: "No default kettle.")
                        }
                    } else {
                        Button("Make default", systemImage: "star") {
                            send(["default": true], notice: "New brews start with this kettle.")
                        }
                    }
                }
                Button(kettle.archivedAt == nil ? "Archive" : "Bring back",
                       systemImage: kettle.archivedAt == nil ? "archivebox" : "arrow.up.bin") {
                    send(["archived": kettle.archivedAt == nil],
                         notice: kettle.archivedAt == nil ? "Archived; its brews keep it." : "Brought back.")
                }
                // Brews keep their kettle: one with brews is archived, not deleted.
                if (kettle.brews ?? 0) == 0 {
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        // Edit on a pushed page, as a brewer or recipe is edited.
        .navigationDestination(isPresented: $editing) {
            PullKettleForm(library: library, session: session, kettle: kettle) { saved in
                if let saved { kettle = saved }
            }
        }
        // Every 2 s while the page is on screen and the app active; stops otherwise.
        .task(id: Poll(id: live ? kettle.id : nil, active: scenePhase == .active)) {
            guard live, scenePhase == .active, let credential = library.credential else { return }
            await link.poll(credential, id: kettle.id)
        }
        // The kettle's menu once it answers (and after it came back).
        .task(id: Poll(id: live ? kettle.id : nil, active: !offline)) {
            guard live, !offline, settings == nil else { return }
            await readSettings()
        }
        .refreshable { await readAgain() }
        .onChange(of: status?.shownTargetC, initial: true) { _, shown in
            // The kettle's target, unless a change made here is on its way.
            if !link.settingTarget, let shown { target = shown }
        }
        .confirmationDialog(confirmingPower == true ? heatTitle : "Switch off",
                            isPresented: Binding(get: { confirmingPower != nil }, set: { if !$0 { confirmingPower = nil } }),
                            titleVisibility: .visible, presenting: confirmingPower) { on in
            Button(on ? heatTitle : "Switch off") { power(on) }
        } message: { _ in
            Text("Send this command to \(kettle.name).")
        }
        .confirmationDialog("Delete \(kettle.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete kettle", role: .destructive, action: delete)
        } message: {
            Text("No brew uses it. This can’t be undone.")
        }
        .alert("Archive instead?", isPresented: Binding(get: { offeringArchive != nil },
                                                        set: { if !$0 { offeringArchive = nil } })) {
            Button("Archive") { send(["archived": true], notice: "Archived; its brews keep it.") }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(offeringArchive ?? "")
        }
    }

    private struct Poll: Equatable {
        let id: String?
        let active: Bool
    }

    // MARK: Live

    private var heatTitle: String {
        (status?.shownTargetC).map { "Heat to \(KettleText.degrees($0))" } ?? "Heat"
    }

    private var liveStatus: some View {
        Section("On the kettle") {
            if offline, status != nil {
                Text("The \(kettle.name) doesn’t answer at \(kettle.address ?? ""). Is it plugged in and on the Wi-Fi?")
                    .foregroundStyle(Palette.muted)
            }
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    Circle().fill(KettleText.dot(status).color).frame(width: 8, height: 8)
                    Text(status?.label ?? "–")
                }
                .accessibilityElement(children: .combine)
            }
            LabeledContent("Water temperature", value: KettleText.reading(status?.tempC))
            LabeledContent("Target", value: KettleText.reading(status?.targetC))
            if let error = link.error {
                Text(error).font(.footnote).foregroundStyle(Palette.amber)
            }
            if let status, !status.isOffline {
                Button {
                    confirmingPower = !status.isOn
                } label: {
                    HStack(spacing: 8) {
                        Label(status.isOn ? "Switch off" : "Heat", systemImage: "power")
                        if link.switching { ProgressView().controlSize(.mini) }
                    }
                }
                .disabled(link.switching || status.state == "lifted")
                .accessibilityIdentifier("kettle-power")
            }
            // As on a machine's page: read now, errors at the top.
            Button("Read again") { Task { await readAgain() } }.disabled(operation.busy)
        }
        .monospacedDigit()
    }

    private var temperature: some View {
        Section {
            let value = Binding<Double>(get: { target ?? 93 }, set: { celsius in
                let next = KettleText.target(celsius)
                guard next != target, let credential = library.credential else { return }
                target = next
                link.sendTarget(credential, id: kettle.id, celsius: next)
            })
            HStack(spacing: 8) {
                Text("Target").lineLimit(1)
                Spacer(minLength: 4)
                if link.settingTarget { ProgressView().controlSize(.mini) }
                Text(target.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–")
                    .monospacedDigit()
                Text("°C").foregroundStyle(Palette.muted)
                Stepper("Target", value: value, in: KettleText.targetRange, step: 0.5).labelsHidden().fixedSize()
            }
            .disabled(offline || target == nil)
            .accessibilityElement(children: .combine)
            .accessibilityValue(target.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) degrees" } ?? "Unknown")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: value.wrappedValue = (target ?? 93) + 0.5
                case .decrement: value.wrappedValue = (target ?? 93) - 0.5
                @unknown default: break
                }
            }
        } header: {
            Text("Temperature")
        } footer: {
            if let pending = status?.pendingTargetC, !link.settingTarget {
                Text("Set to \(pending.formatted(.number.precision(.fractionLength(1)))) °C; the kettle shows the half degree once it heats.")
            } else {
                Text("40–100 °C in half degrees. The brew screen sets it from the recipe; you can always change it there.")
            }
        }
    }

    private var menuSettings: some View {
        Section {
            if let settingsError { Text(settingsError).font(.footnote).foregroundStyle(Palette.amber) }
            if let settingsNotice { Text(settingsNotice).font(.footnote).foregroundStyle(Palette.green) }
            let menu = Binding<WebKettleSettings>(get: { edited ?? settings ?? Self.blank },
                                                  set: { edited = $0; settingsNotice = nil })
            stepperRow("Hold", value: menu.holdMin, range: 0...60, unit: "min")
            stepperRow("Chime", value: menu.chime, range: 0...10, unit: "of 10")
            segmented("Pre-boil", selection: menu.preBoil, options: [(false, "Off"), (true, "On")])
            segmented("Units", selection: menu.celsius, options: [(true, "°C"), (false, "°F")])
            segmented("Clock", selection: menu.clockMode, options: [(0, "Off"), (1, "Digital"), (2, "Analog")])
            stepperRow("Altitude", value: menu.altitudeM, range: 0...9999, unit: "m", step: 10)
            Button {
                saveSettings()
            } label: {
                HStack(spacing: 8) {
                    Label("Save", systemImage: "checkmark")
                    if savingSettings { ProgressView().controlSize(.mini) }
                }
            }
            .disabled(menuChanges.isEmpty || savingSettings)
        } header: {
            Text("On the kettle’s menu")
        } footer: {
            Text("Hold: how long it keeps the temperature; 0 is off. Chime: 0 is silent. Pre-boil boils first, then cools to the target. Units: on the kettle’s display. Altitude: where water boils lower, the kettle stops short of it.")
        }
        .disabled(settings == nil || offline)
    }

    private static let blank = WebKettleSettings(holdMin: 0, chime: 0, preBoil: false, altitudeM: 0, celsius: true, clockMode: 0)

    private func stepperRow(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String,
                            step: Int = 1) -> some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            Text(settings == nil ? "–" : value.wrappedValue.formatted()).monospacedDigit()
            Text(unit).foregroundStyle(Palette.muted)
            Stepper(title, value: value, in: range, step: step).labelsHidden().fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(value.wrappedValue) \(unit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value.wrappedValue = min(value.wrappedValue + step, range.upperBound)
            case .decrement: value.wrappedValue = max(value.wrappedValue - step, range.lowerBound)
            @unknown default: break
            }
        }
    }

    private func segmented<Value: Hashable>(_ title: String, selection: Binding<Value>,
                                            options: [(Value, String)]) -> some View {
        PullSegmentedRow {
            Text(title)
        } control: {
            Picker(title, selection: selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// Only what changed goes to the kettle.
    private var menuChanges: [String: Any] {
        guard let settings, let edited else { return [:] }
        var fields: [String: Any] = [:]
        if edited.holdMin != settings.holdMin { fields["hold_min"] = edited.holdMin }
        if edited.chime != settings.chime { fields["chime"] = edited.chime }
        if edited.preBoil != settings.preBoil { fields["pre_boil"] = edited.preBoil }
        if edited.altitudeM != settings.altitudeM { fields["altitude_m"] = edited.altitudeM }
        if edited.celsius != settings.celsius { fields["celsius"] = edited.celsius }
        if edited.clockMode != settings.clockMode { fields["clock_mode"] = edited.clockMode }
        return fields
    }

    /// Read again (the button, or a pull): the status, and the menu while it answers.
    private func readAgain() async {
        guard live, let credential = library.credential else { return }
        await link.read(credential, id: kettle.id)
        if !offline { await readSettings(keepEdits: menuChanges.isEmpty ? false : true) }
    }

    private func readSettings(keepEdits: Bool = false) async {
        guard let credential = library.credential else { return }
        do {
            let read = try await PullWebAPI.kettleSettings(credential, id: kettle.id)
            guard !Task.isCancelled else { return }
            settings = read
            if edited == nil || !keepEdits { edited = read }
            settingsError = nil
        } catch {
            guard !Task.isCancelled else { return }
            settingsError = PullWebError.message(error)
        }
    }

    private func saveSettings() {
        let fields = menuChanges
        guard !fields.isEmpty, !savingSettings, let credential = library.credential else { return }
        savingSettings = true
        settingsNotice = nil
        Task {
            defer { savingSettings = false }
            do {
                let saved = try await PullWebAPI.updateKettleSettings(credential, id: kettle.id, fields: fields)
                settings = saved
                edited = saved
                settingsError = nil
                settingsNotice = "Saved on the kettle."
            } catch {
                settingsError = PullWebError.message(error)
            }
        }
    }

    private func power(_ on: Bool) {
        guard live, let credential = library.credential else { return }
        Task { await link.power(credential, id: kettle.id, on: on) }
    }

    // MARK: Details

    private var details: some View {
        Section {
            LabeledContent("Type", value: kettle.typeLabel)
            if kettle.isSmart, let address = kettle.address { LabeledContent("Address", value: address) }
            LabeledContent("Brews", value: (kettle.brews ?? 0).formatted())
            if kettle.archivedAt != nil { LabeledContent("Status", value: "Archived: not offered for new brews") }
            if let note = kettle.note, !note.isEmpty { Text(note).foregroundStyle(Palette.muted) }
        } header: {
            Text("Kettle")
        } footer: {
            if !kettle.isSmart {
                Text("Brews record that they used it; the temperature stays what you type. Give it a smart type and an address under Edit if it can be reached on your network.")
            } else if let brews = kettle.brews, brews > 0 {
                Text("Used in \(brewCount(brews)), so it can’t be deleted. Archive it to stop offering it for new brews; its brews keep it.")
            } else {
                Text("A new filter brew takes the last brew’s kettle, else the default.")
            }
        }
    }

    private func send(_ fields: [String: Any], notice: String) {
        let id = kettle.id
        Task {
            await operation.run(library, session: session, notice: notice) { credential in
                let saved: WebKettle = try await PullWebAPI.saveGear(credential, resource: "kettles", id: id, fields: fields)
                if saved.id != id { throw PullWebError.invalidResponse }
                return saved
            } apply: { saved in
                kettle = saved
                kettlesChanged()
            }
        }
    }

    private func delete() {
        let kettle = kettle
        Task {
            var refused: String?
            await operation.run(library, session: session) { credential in
                do {
                    try await PullWebAPI.deleteGear(credential, resource: "kettles", id: kettle.id)
                    return true
                } catch let refusal as WebServerRefusal where refusal.status == 409 {
                    refused = refusal.message
                    return false
                } catch PullWebError.status(409) {
                    refused = "\(kettle.name) is used by a brew."
                    return false
                }
            } apply: { deleted in
                guard deleted else { return }
                kettlesChanged()
                dismiss()
            }
            if let refused { offeringArchive = refused }
        }
    }
}

/// A kettle's name, type, address and note: Add kettle, and a kettle's Edit.
struct PullKettleForm: View {
    let library: PullWebLibrary
    let session: UUID
    /// Nil: a new kettle.
    let original: WebKettle?
    let changed: (WebKettle?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = WebSettingsOperation()
    @State private var name: String
    @State private var kind: String
    @State private var address: String
    @State private var note: String
    /// The drawing at the top: picked by hand, or Automatic following the type, name and note.
    @State private var drawing: GearPictureDraft
    /// The drawings to choose from; nil from an older server (no field).
    @State private var pictures: GearPictureList?
    @State private var choosingPicture = false

    init(library: PullWebLibrary, session: UUID, kettle: WebKettle?, changed: @escaping (WebKettle?) -> Void) {
        self.library = library
        self.session = session
        self.original = kettle
        self.changed = changed
        _name = State(initialValue: kettle?.name ?? "")
        _kind = State(initialValue: kettle?.kind ?? "")
        _address = State(initialValue: kettle?.address ?? "")
        _note = State(initialValue: kettle?.note ?? "")
        _drawing = State(initialValue: GearPictureDraft(kind: .kettle, saved: kettle?.picture, shown: kettle?.pictureShown))
    }

    /// A drawing at the top: a saved kettle from a server that has them, a
    /// new one once the drawings are read.
    private var hasDrawing: Bool { GearPictureArt.formHasDrawing(isNew: original == nil, list: pictures, savedShown: original?.pictureShown) }

    private var smartKind: Bool { !kind.isEmpty }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if hasDrawing {
                GearPictureEditHeader(draft: drawing, list: pictures, title: original?.name ?? "New kettle",
                                      subtitle: original?.typeLabel, archived: original?.archivedAt != nil) {
                    choosingPicture = true
                }
            }
            Section {
                PullFieldRow(title: "Name", text: $name, prompt: "Required")
                Picker("Type", selection: $kind) {
                    Text("Plain kettle").tag("")
                    ForEach(WebKettle.kinds, id: \.id) { Text($0.label).tag($0.id) }
                    // A kind this app doesn't know yet stays as it is.
                    if !kind.isEmpty, !WebKettle.kinds.contains(where: { $0.id == kind }) { Text(kind).tag(kind) }
                }
                .pickerStyle(.menu)
                if smartKind {
                    PullFieldRow(title: "Address", text: $address, prompt: "fellow-ekg-pro.lan")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                PullFieldRow(title: "Note", text: $note, prompt: "Optional")
            } footer: {
                if smartKind {
                    Text("Its host name or IP on your network. Your server talks to it; the app and the watch go through the server.")
                } else {
                    Text("A plain kettle is a name for your brews. A smart one is shown live and set from PULL.")
                }
            }
        }
        .disabled(operation.busy)
        .task {
            if let credential = library.credential { pictures = await PullWebAPI.pictures(credential) }
        }
        .gearPictureForm(draft: $drawing, list: pictures, choosing: $choosingPicture, credential: library.credential,
                         query: hasDrawing ? GearPictureMatch.query(kind: .kettle, name: name, note: note, type: kind) : nil)
        // A new one's header says New kettle: no title over it.
        .gearFormTitle(original == nil ? "Add kettle" : "Edit kettle", hidden: original == nil && hasDrawing)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Add is a sheet (Cancel); Edit a pushed page (back).
            if original == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(operation.busy) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(original == nil ? "Add" : "Save", action: save)
                    .disabled(!valid || fields.isEmpty || operation.busy)
            }
        }
        .interactiveDismissDisabled(operation.busy)
        .navigationBarBackButtonHidden(operation.busy)
    }

    private var valid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 60 && note.count <= 200 && host.count <= 200 &&
            (!smartKind || !host.isEmpty)
    }

    /// Everything for a new kettle; for a saved one, what changed.
    private var fields: [String: Any] {
        let host = smartKind ? address.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        var fields: [String: Any]
        if let kettle = original {
            fields = [:]
            if name != kettle.name { fields["name"] = name }
            if kind != (kettle.kind ?? "") { fields["kind"] = kind.isEmpty ? NSNull() : kind }
            if host != (kettle.address ?? "") { fields["address"] = host }
            if note != (kettle.note ?? "") { fields["note"] = note }
        } else {
            fields = ["name": name, "kind": kind, "address": host, "note": note]
        }
        if let change = GearPictureArt.field(saved: original?.picture, picked: drawing.picked, isNew: original == nil) {
            fields["picture"] = change
        }
        return fields
    }

    private func save() {
        let fields = fields
        guard valid, !fields.isEmpty else { return }
        let id = original?.id
        Task {
            await operation.run(library, session: session) { credential in
                let saved: WebKettle = try await PullWebAPI.saveGear(credential, resource: "kettles", id: id, fields: fields)
                if let id, saved.id != id { throw PullWebError.invalidResponse }
                return saved
            } apply: { saved in
                changed(saved)
                kettlesChanged()
                dismiss()
            }
        }
    }
}
#endif
