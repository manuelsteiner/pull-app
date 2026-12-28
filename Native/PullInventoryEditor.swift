#if os(iOS)
import SwiftUI

struct WebInventoryDraft: Identifiable {
    enum Resource: String {
        case hub = "hubs"
        case grinder = "grinders"
        case prep = "prep-tools"

        var label: String {
            switch self {
            case .hub: "hub"
            case .grinder: "grinder"
            case .prep: "prep tool"
            }
        }

        /// Grinders and prep tools have drawings; hubs don't.
        var pictureKind: GearPictureKind? {
            switch self {
            case .hub: nil
            case .grinder: .grinder
            case .prep: .prep
            }
        }
    }

    let id = UUID()
    let resource: Resource
    let entry: WebSettingsRoster.Entry?
}

struct WebInventoryEditor: View {
    let library: PullWebLibrary
    let session: UUID
    let draft: WebInventoryDraft
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = WebSettingsOperation()
    @State private var name: String
    @State private var note: String
    @State private var setting: String
    @State private var archived: Bool
    @State private var isDefault: Bool
    /// A prep tool's mode: which forms offer it.
    @State private var mode: String
    /// A grinder's or prep tool's drawing at the top: picked by hand, or
    /// Automatic following the name and note.
    @State private var drawing: GearPictureDraft?
    /// The drawings to choose from; nil from an older server (no field).
    @State private var pictures: GearPictureList?
    @State private var choosingPicture = false

    init(library: PullWebLibrary, session: UUID, draft: WebInventoryDraft, didSave: @escaping () -> Void) {
        self.library = library
        self.session = session
        self.draft = draft
        self.didSave = didSave
        _name = State(initialValue: draft.entry?.name ?? "")
        _note = State(initialValue: draft.entry?.note ?? "")
        _setting = State(initialValue: draft.entry?.setting ?? "")
        _archived = State(initialValue: draft.entry?.archivedAt != nil)
        _isDefault = State(initialValue: draft.entry?.defaultForNew == true)
        _mode = State(initialValue: draft.entry?.mode ?? "espresso")
        _drawing = State(initialValue: draft.resource.pictureKind.map {
            GearPictureDraft(kind: $0, saved: draft.entry?.picture, shown: draft.entry?.pictureShown)
        })
    }

    /// A drawing at the top: a saved grinder or prep tool from a server that
    /// has them, a new one once the drawings are read; never a hub.
    private var hasDrawing: Bool {
        guard drawing != nil else { return false }
        return GearPictureArt.formHasDrawing(isNew: draft.entry == nil, list: pictures, savedShown: draft.entry?.pictureShown)
    }

    private var drawingBinding: Binding<GearPictureDraft> {
        Binding(get: { drawing ?? GearPictureDraft(kind: .grinder, saved: nil, shown: nil) },
                set: { drawing = $0 })
    }

    private var matchQuery: String? {
        guard hasDrawing, let kind = drawing?.kind else { return nil }
        return GearPictureMatch.query(kind: kind, name: name, note: note)
    }

    var body: some View {
        NavigationStack {
            PullForm {
                WebSettingsFeedback(operation: operation)
                if hasDrawing, let drawing {
                    GearPictureEditHeader(draft: drawing, list: pictures,
                                          title: draft.entry?.name ?? "New " + draft.resource.label,
                                          subtitle: draft.entry?.setting, archived: draft.entry?.archivedAt != nil) {
                        choosingPicture = true
                    }
                }
                PullFieldRow(title: "Name", text: $name, prompt: "Required")
                if draft.resource == .hub, let hub = draft.entry {
                    NavigationLink("Machine assignment") {
                        PullHubMachineAssignment(library: library, session: session, hubID: hub.id, hubName: hub.name)
                    }
                }
                if draft.resource == .prep {
                    PullFieldRow(title: "Setting", text: $setting, prompt: "Optional")
                    PullSegmentedRow {
                        Text("Used for")
                    } control: {
                        Picker("Used for", selection: $mode) {
                            Text("Espresso").tag("espresso")
                            Text("Filter").tag("filter")
                            Text("Both").tag("both")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                if draft.resource != .hub { PullFieldRow(title: "Note", text: $note, prompt: "Optional") }
                if draft.entry != nil && draft.resource != .hub {
                    Section {
                        Toggle("Archived", isOn: $archived)
                        if draft.resource == .grinder {
                            Toggle("Default for new shots", isOn: $isDefault).disabled(archived)
                        }
                    } footer: {
                        if draft.resource == .grinder {
                            Text("A new shot takes the grinder of the last shot, else the default. A filter brew takes the grinder of the last filter brew.")
                        }
                    }
                }
            }
            .disabled(operation.busy)
            .gearPictureForm(draft: drawingBinding, list: pictures, choosing: $choosingPicture,
                             credential: library.credential, query: matchQuery)
            // A new one's header says New grinder: no title over it.
            .gearFormTitle((draft.entry == nil ? "Add " : "Edit ") + draft.resource.label,
                           hidden: draft.entry == nil && hasDrawing)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(operation.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if operation.busy {
                        ProgressView()
                    } else {
                        Button("Save", action: save).disabled(!valid || fields.isEmpty)
                    }
                }
            }
        }
        .interactiveDismissDisabled(operation.busy)
        .task {
            if draft.resource.pictureKind != nil, let credential = library.credential {
                pictures = await PullWebAPI.pictures(credential)
            }
        }
        .onChange(of: archived) { _, value in
            if value { isDefault = false }
        }
    }

    private var valid: Bool {
        let prep = draft.resource == .prep
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            name.unicodeScalars.count <= (prep ? 40 : 60) &&
            note.unicodeScalars.count <= (prep ? 200 : 500) &&
            setting.unicodeScalars.count <= 40 &&
            (!prep || [name, setting, note].allSatisfy {
                $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
            })
    }

    private var fields: [String: Any] {
        let entry = draft.entry
        var fields: [String: Any] = [:]
        if name != entry?.name { fields["name"] = name }
        if draft.resource != .hub, note != (entry?.note ?? "") { fields["note"] = note }
        if draft.resource == .prep, setting != (entry?.setting ?? "") { fields["setting"] = setting }
        if draft.resource == .prep, mode != (entry?.mode ?? "espresso") { fields["mode"] = mode }
        if let drawing,
           let change = GearPictureArt.field(saved: entry?.picture, picked: drawing.picked, isNew: entry == nil) {
            fields["picture"] = change
        }
        if let entry, draft.resource != .hub {
            if archived != (entry.archivedAt != nil) { fields["archived"] = archived }
            if draft.resource == .grinder, !archived, isDefault != (entry.defaultForNew == true) {
                fields["default_for_new"] = isDefault
            }
        }
        return fields
    }

    private func save() {
        let fields = fields
        guard valid, !fields.isEmpty else { return }
        Task {
            await operation.run(library, session: session) { credential in
                let route = draft.resource.rawValue
                let path = try draft.entry.map { try PullWebAPI.settingsRecordPath(route, id: $0.id) } ?? [route]
                let saved: WebSettingsRoster.Entry = try await PullWebAPI.updateSettings(
                    credential, path: path, method: draft.entry == nil ? "POST" : "PATCH", fields: fields)
                if let original = draft.entry, saved.id != original.id { throw PullWebError.invalidResponse }
                return saved
            } apply: { (_: WebSettingsRoster.Entry) in
                didSave()
                dismiss()
            }
        }
    }
}
#endif
