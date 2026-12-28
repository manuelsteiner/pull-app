#if os(iOS)
import SwiftUI

// Settings' Brewers and Recipes (docs/api.md "Filter brews"): the lists,
// an editor for each, Archive and Delete as in Pull Web's settings.

extension Notification.Name {
    /// A brewer or recipe was added, changed, archived or deleted: Brew
    /// mode's pickers read their lists again.
    static let pullGearChanged = Notification.Name("PullGearChanged")
}

/// What the brewer and recipe lists show: the live ones in the pickers'
/// order, the archived ones apart.
enum PullGearOrder {
    /// By name, as the brewer picker lists them.
    static func brewers(_ list: [WebBrewer]) -> [WebBrewer] {
        list.sorted { byName($0.name, $1.name, $0.id, $1.id) }
    }

    /// By method (in Brew mode's order), then name, as the recipe picker.
    static func recipes(_ list: [WebRecipe]) -> [WebRecipe] {
        func rank(_ method: String) -> Int { BrewMethod.allCases.firstIndex { $0.rawValue == method } ?? .max }
        return list.sorted {
            rank($0.method) != rank($1.method) ? rank($0.method) < rank($1.method)
                : byName($0.name, $1.name, $0.id, $1.id)
        }
    }

    private static func byName(_ a: String, _ b: String, _ idA: String, _ idB: String) -> Bool {
        let order = a.localizedCaseInsensitiveCompare(b)
        return order == .orderedSame ? idA < idB : order == .orderedAscending
    }
}

private func brewCount(_ n: Int) -> String { n == 1 ? "1 brew" : "\(n) brews" }

private func gearChanged() { NotificationCenter.default.post(name: .pullGearChanged, object: nil) }

// MARK: - Brewers

struct PullBrewersSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var brewers: [WebBrewer] = []
    @State private var loaded = false
    @State private var adding = false
    @State private var showArchived = false

    private var active: [WebBrewer] { PullGearOrder.brewers(brewers.filter { $0.archivedAt == nil }) }
    private var archived: [WebBrewer] { PullGearOrder.brewers(brewers.filter { $0.archivedAt != nil }) }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: !loaded)
            if loaded {
                Section {
                    if active.isEmpty { Text("No brewers yet.").foregroundStyle(Palette.muted) }
                    ForEach(active) { link($0) }
                } footer: {
                    Text("The brewers Brew mode offers, on the iPhone, iPad and Apple Watch.")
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
        .navigationTitle("Brewers")
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            Button("Add brewer", systemImage: "plus") { adding = true }.disabled(!loaded)
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PullBrewerEditor(library: library, session: session, brewer: nil) { _ in
                    Task { await load() }
                }
            }
        }
    }

    private func link(_ brewer: WebBrewer) -> some View {
        NavigationLink {
            // The list reads again when it is back on screen (`.task`):
            // reloading now could take this row, and the page, away.
            PullBrewerEditor(library: library, session: session, brewer: brewer) { _ in }
        } label: {
            GearPictureRow(shown: brewer.pictureShown, kind: .brewer, archived: brewer.archivedAt != nil) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(brewer.name)
                    Text(([brewer.label] + [brewer.brews.map(brewCount)].compactMap { $0 }).joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private func load() async {
        await operation.run(library, session: session) { try await PullWebAPI.brewers($0) } apply: { list in
            brewers = list
            loaded = true
        }
    }
}

struct PullBrewerEditor: View {
    let library: PullWebLibrary
    let session: UUID
    /// Nil: a new brewer, in a sheet.
    let original: WebBrewer?
    /// The saved brewer, nil after a delete.
    let changed: (WebBrewer?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = WebSettingsOperation()
    @State private var brewer: WebBrewer?
    @State private var name: String
    @State private var method: String
    @State private var note: String
    /// The drawing at the top: picked by hand, or Automatic following the name.
    @State private var drawing: GearPictureDraft
    /// The drawings to choose from; nil from an older server (no field).
    @State private var pictures: GearPictureList?
    @State private var choosingPicture = false
    @State private var confirmingDelete = false
    /// The button whose request runs ("save", "archive", "delete").
    @State private var running: String?
    /// The server refused the delete (a brew uses it): offer Archive.
    @State private var offeringArchive: String?

    init(library: PullWebLibrary, session: UUID, brewer: WebBrewer?, changed: @escaping (WebBrewer?) -> Void) {
        self.library = library
        self.session = session
        self.original = brewer
        self.changed = changed
        _brewer = State(initialValue: brewer)
        _name = State(initialValue: brewer?.name ?? "")
        _method = State(initialValue: brewer?.method ?? BrewMethod.pourover.rawValue)
        _note = State(initialValue: brewer?.note ?? "")
        _drawing = State(initialValue: GearPictureDraft(kind: .brewer, saved: brewer?.picture, shown: brewer?.pictureShown))
    }

    /// A drawing at the top: a saved brewer from a server that has them, a
    /// new one once the drawings are read.
    private var hasDrawing: Bool { GearPictureArt.formHasDrawing(isNew: original == nil, list: pictures, savedShown: brewer?.pictureShown) }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if hasDrawing {
                GearPictureEditHeader(draft: drawing, list: pictures, title: brewer?.name ?? "New brewer",
                                      subtitle: brewer?.label, archived: brewer?.archivedAt != nil) {
                    choosingPicture = true
                }
            }
            Section {
                PullFieldRow(title: "Name", text: $name, prompt: "Required")
                PullMethodPicker(method: $method)
                PullFieldRow(title: "Note", text: $note, prompt: "Optional")
            }
            if let brewer {
                Section {
                    LabeledContent("Brews", value: "\(brewer.brews ?? 0)")
                    if brewer.archivedAt != nil { LabeledContent("Status", value: "Archived") }
                }
                Section {
                    Button(action: save) {
                        PullBusyLabel(busy: running == "save") { Label("Save", systemImage: "checkmark") }
                    }
                    .disabled(!valid || fields.isEmpty)
                }
                Section {
                    Button {
                        setArchived(brewer.archivedAt == nil)
                    } label: {
                        PullBusyLabel(busy: running == "archive") {
                            Label(brewer.archivedAt == nil ? "Archive" : "Unarchive",
                                  systemImage: brewer.archivedAt == nil ? "archivebox" : "arrow.up.bin")
                        }
                    }
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        PullBusyLabel(busy: running == "delete") { Label("Delete", systemImage: "trash") }
                    }
                    .disabled((brewer.brews ?? 0) > 0)
                } footer: {
                    if let brews = brewer.brews, brews > 0 {
                        Text("Used in \(brewCount(brews)), so it can’t be deleted. Archive it to take it out of Brew mode; its brews keep it.")
                    } else {
                        Text("Archived brewers leave Brew mode’s picker; no brew used this one, so it can also be deleted.")
                    }
                }
            }
        }
        .disabled(operation.busy)
        .task {
            if let credential = library.credential { pictures = await PullWebAPI.pictures(credential) }
        }
        .gearPictureForm(draft: $drawing, list: pictures, choosing: $choosingPicture, credential: library.credential,
                         query: hasDrawing ? GearPictureMatch.query(kind: .brewer, name: name, note: note, method: method) : nil)
        // With the drawing, its header names the brewer (or says New brewer).
        .gearFormTitle(original == nil ? "Add brewer" : (hasDrawing ? "Brewer" : (brewer?.name ?? "Brewer")),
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
        .confirmationDialog("Delete \(brewer?.name ?? "brewer")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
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
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 60 && note.trimmingCharacters(in: .whitespacesAndNewlines).count <= 200
    }

    private var fields: [String: Any] {
        var fields: [String: Any]
        if let brewer {
            fields = [:]
            if name != brewer.name { fields["name"] = name }
            if method != brewer.method { fields["method"] = method }
            if note != (brewer.note ?? "") { fields["note"] = note }
        } else {
            fields = ["name": name, "method": method, "note": note]
        }
        if let change = GearPictureArt.field(saved: brewer?.picture, picked: drawing.picked, isNew: brewer == nil) {
            fields["picture"] = change
        }
        return fields
    }

    private func save() { send(fields, notice: "Brewer saved.", action: "save") }

    private func setArchived(_ archived: Bool) {
        send(["archived": archived], notice: archived ? "Brewer archived." : "Brewer unarchived.", action: "archive")
    }

    private func send(_ fields: [String: Any], notice: String, action: String) {
        guard !fields.isEmpty, !operation.busy else { return }
        let id = brewer?.id
        Task {
            running = action
            defer { running = nil }
            await operation.run(library, session: session, notice: id == nil ? nil : notice) { credential in
                let saved: WebBrewer = try await PullWebAPI.saveGear(credential, resource: "brewers", id: id, fields: fields)
                if let id, saved.id != id { throw PullWebError.invalidResponse }
                return saved
            } apply: { saved in
                brewer = saved
                name = saved.name
                method = saved.method
                note = saved.note ?? ""
                drawing.saved(picture: saved.picture, shown: saved.pictureShown)
                changed(saved)
                gearChanged()
                if id == nil { dismiss() }
            }
        }
    }

    private func delete() {
        guard let brewer, !operation.busy else { return }
        Task {
            running = "delete"
            defer { running = nil }
            var refused: String?
            await operation.run(library, session: session) { credential in
                do {
                    try await PullWebAPI.deleteGear(credential, resource: "brewers", id: brewer.id)
                    return true
                } catch let refusal as WebServerRefusal where refusal.status == 409 {
                    refused = refusal.message
                    return false
                } catch PullWebError.status(409) {
                    refused = "\(brewer.name) is used by a brew."
                    return false
                }
            } apply: { deleted in
                guard deleted else { return }
                changed(nil)
                gearChanged()
                dismiss()
            }
            if let refused { offeringArchive = refused + " Archive it to take it out of Brew mode." }
        }
    }
}

// MARK: - Recipes

struct PullRecipesSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var recipes: [WebRecipe] = []
    @State private var loaded = false
    @State private var adding = false
    @State private var showArchived = false

    private var active: [WebRecipe] { PullGearOrder.recipes(recipes.filter { $0.archivedAt == nil }) }
    private var archived: [WebRecipe] { PullGearOrder.recipes(recipes.filter { $0.archivedAt != nil }) }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: !loaded)
            if loaded {
                Section {
                    if active.isEmpty { Text("No recipes yet.").foregroundStyle(Palette.muted) }
                    ForEach(active) { link($0) }
                } footer: {
                    Text("Brew mode offers a brewer the recipes of its method.")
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
        .navigationTitle("Recipes")
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            Button("Add recipe", systemImage: "plus") { adding = true }.disabled(!loaded)
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PullRecipeEditor(library: library, session: session, recipe: nil) { _ in
                    Task { await load() }
                }
            }
        }
    }

    private func link(_ recipe: WebRecipe) -> some View {
        NavigationLink {
            // The list reads again when it is back on screen (`.task`):
            // reloading now could take this row, and the page, away.
            PullRecipeEditor(library: library, session: session, recipe: recipe) { _ in }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(recipe.name)
                Text(summary(recipe)).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    /// "Pour over · 15.0 g to 250.0 g · 3 brews".
    private func summary(_ recipe: WebRecipe) -> String {
        let amounts: String? = switch (recipe.doseDg, recipe.waterDg) {
        case let (dose?, water?): "\(tenths(dose)) g to \(tenths(water)) g"
        case let (dose?, nil): "\(tenths(dose)) g"
        case let (nil, water?): "\(tenths(water)) g water"
        default: nil
        }
        return [BrewMethod.label(recipe.method) ?? recipe.method, amounts, recipe.brews.map(brewCount)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func load() async {
        await operation.run(library, session: session) { try await PullWebAPI.recipes($0) } apply: { list in
            recipes = list
            loaded = true
        }
    }
}

struct PullRecipeEditor: View {
    let library: PullWebLibrary
    let session: UUID
    /// Nil: a new recipe, in a sheet.
    let original: WebRecipe?
    /// The saved recipe, nil after a delete.
    let changed: (WebRecipe?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var operation = WebSettingsOperation()
    @State private var recipe: WebRecipe?
    @State private var name = ""
    @State private var method = BrewMethod.pourover.rawValue
    @State private var dose = ""
    @State private var water = ""
    @State private var temperature = ""
    @State private var source = ""
    @State private var text = ""
    @State private var inputError: String?
    @State private var confirmingDelete = false
    /// The button whose request runs ("save", "archive", "delete").
    @State private var running: String?

    init(library: PullWebLibrary, session: UUID, recipe: WebRecipe?, changed: @escaping (WebRecipe?) -> Void) {
        self.library = library
        self.session = session
        self.original = recipe
        self.changed = changed
        _recipe = State(initialValue: recipe)
        if let recipe {
            let form = Fields(recipe)
            _name = State(initialValue: form.name)
            _method = State(initialValue: form.method)
            _dose = State(initialValue: form.dose)
            _water = State(initialValue: form.water)
            _temperature = State(initialValue: form.temperature)
            _source = State(initialValue: form.source)
            _text = State(initialValue: form.text)
        }
    }

    /// The fields as the form shows them.
    private struct Fields: Equatable {
        var name: String
        var method: String
        var dose: String
        var water: String
        var temperature: String
        var source: String
        var text: String

        init(_ recipe: WebRecipe) {
            name = recipe.name
            method = recipe.method
            dose = recipe.doseDg.map(tenths) ?? ""
            water = recipe.waterDg.map(tenths) ?? ""
            temperature = recipe.waterTempC.map { tenths(Int(($0 * 10).rounded())) } ?? ""
            source = recipe.sourceUrl ?? ""
            text = recipe.text ?? ""
        }
    }

    private var cues: [BrewCue] { BrewCue.parse(text) }

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation)
            if let inputError { Text(inputError).font(.footnote).foregroundStyle(Palette.amber) }
            Section {
                PullFieldRow(title: "Name", text: $name, prompt: "Required")
                PullMethodPicker(method: $method)
            }
            Section {
                PullFieldRow(title: "Coffee", text: $dose, prompt: "Not set", unit: "g").keyboardType(.decimalPad)
                PullFieldRow(title: "Water", text: $water, prompt: "Not set", unit: "g").keyboardType(.decimalPad)
                if let ratio = ratio { LabeledContent("Ratio", value: brewRatioText(ratio)) }
                PullFieldRow(title: "Temperature", text: $temperature, prompt: "Not set", unit: "°C").keyboardType(.decimalPad)
            } footer: {
                Text("Brew mode takes these as the next brew’s targets when the recipe is picked.")
            }
            Section {
                PullFieldRow(title: "Source", text: $source, prompt: "Optional")
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let url = URL(string: source.trimmingCharacters(in: .whitespaces)),
                   ["http", "https"].contains(url.scheme ?? ""), url.host() != nil {
                    Link("Open source", destination: url)
                }
            }
            Section {
                TextField("Recipe", text: $text,
                          prompt: Text("Rinse paper, preheat.\n0:00 bloom to 50 g\n0:45 to 150 g\n1:45 swirl, let it draw down"),
                          axis: .vertical)
                    .lineLimit(6...)
                    .font(.body.monospacedDigit())
            } header: {
                Text("Recipe")
            } footer: {
                Text("A line that starts with a time, like “0:45 to 150 g”, becomes a step at that time; “to 150 g” is the weight to reach. Other lines are notes.")
            }
            Section("Steps") {
                if cues.isEmpty {
                    Text("No steps yet.").foregroundStyle(Palette.muted)
                }
                ForEach(Array(cues.enumerated()), id: \.offset) { _, cue in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(brewClock(cue.atS * 10)).monospacedDigit().foregroundStyle(Palette.muted)
                            .frame(minWidth: 40, alignment: .leading)
                        Text(cue.text.isEmpty ? "Step" : cue.text)
                        Spacer(minLength: 8)
                        if let grams = cue.toG {
                            Text(grams.formatted(.number.precision(.fractionLength(0...1))) + " g")
                                .monospacedDigit().foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let recipe {
                Section {
                    LabeledContent("Brews", value: "\(recipe.brews ?? 0)")
                    if recipe.archivedAt != nil { LabeledContent("Status", value: "Archived") }
                }
                Section {
                    Button(action: save) {
                        PullBusyLabel(busy: running == "save") { Label("Save", systemImage: "checkmark") }
                    }
                    .disabled(!changedForm)
                }
                Section {
                    Button {
                        send(["archived": recipe.archivedAt == nil],
                             notice: recipe.archivedAt == nil ? "Recipe archived." : "Recipe unarchived.", action: "archive")
                    } label: {
                        PullBusyLabel(busy: running == "archive") {
                            Label(recipe.archivedAt == nil ? "Archive" : "Unarchive",
                                  systemImage: recipe.archivedAt == nil ? "archivebox" : "arrow.up.bin")
                        }
                    }
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        PullBusyLabel(busy: running == "delete") { Label("Delete", systemImage: "trash") }
                    }
                } footer: {
                    Text("Archived recipes leave Brew mode’s picker. Deleting keeps the recipe text in the brews made with it.")
                }
            }
        }
        .disabled(operation.busy)
        .navigationTitle(original == nil ? "Add recipe" : (recipe?.name ?? "Recipe"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if original == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(operation.busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if operation.busy {
                        ProgressView()
                    } else {
                        Button("Add", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .interactiveDismissDisabled(operation.busy)
        .confirmationDialog("Delete \(recipe?.name ?? "recipe")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            if let brews = recipe?.brews, brews > 0 {
                Text("Its \(brewCount(brews)) keep the recipe text. This can’t be undone.")
            } else {
                Text("This can’t be undone.")
            }
        }
    }

    private var ratio: Double? {
        let d = try? recipeTenths(dose, range: 10...2000, label: "Coffee")
        let w = try? recipeTenths(water, range: 100...50000, label: "Water")
        return brewRatio(waterDg: w ?? nil, doseDg: d ?? nil)
    }

    private var current: Fields? {
        guard var form = recipe.map(Fields.init) else { return nil }
        form.name = name; form.method = method; form.dose = dose; form.water = water
        form.temperature = temperature; form.source = source; form.text = text
        return form
    }

    private var changedForm: Bool { current != recipe.map(Fields.init) }

    /// The fields to send: everything for a new recipe; for a saved one,
    /// what changed (`null` clears an optional number or the source).
    private func fields() throws -> [String: Any] {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= 80 else {
            throw RecipeInputError("A recipe’s name is 1 to 80 characters.")
        }
        guard text.count <= 4000 else { throw RecipeInputError("The recipe is at most 4,000 characters.") }
        let doseDg = try recipeTenths(dose, range: 10...2000, label: "Coffee")
        let waterDg = try recipeTenths(water, range: 100...50000, label: "Water")
        let tempC = try recipeTenths(temperature, range: 0...1000, label: "Temperature").map { Double($0) / 10 }
        let url = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard url.isEmpty || ((url.hasPrefix("https://") || url.hasPrefix("http://")) && url.count <= 500) else {
            throw RecipeInputError("The source is a web address (http or https), at most 500 characters.")
        }
        func value(_ v: Any?) -> Any { v ?? NSNull() }
        guard let recipe else {
            var all: [String: Any] = ["name": name, "method": method, "text": text]
            if let doseDg { all["dose_dg"] = doseDg }
            if let waterDg { all["water_dg"] = waterDg }
            if let tempC { all["water_temp_c"] = tempC }
            if !url.isEmpty { all["source_url"] = url }
            return all
        }
        let before = Fields(recipe)
        var fields: [String: Any] = [:]
        if name != before.name { fields["name"] = name }
        if method != before.method { fields["method"] = method }
        if dose != before.dose { fields["dose_dg"] = value(doseDg) }
        if water != before.water { fields["water_dg"] = value(waterDg) }
        if temperature != before.temperature { fields["water_temp_c"] = value(tempC) }
        if source != before.source { fields["source_url"] = url.isEmpty ? NSNull() : url }
        if text != before.text { fields["text"] = text }
        return fields
    }

    private func save() {
        do {
            let fields = try fields()
            inputError = nil
            send(fields, notice: "Recipe saved.", action: "save")
        } catch {
            inputError = error.localizedDescription
        }
    }

    private func send(_ fields: [String: Any], notice: String, action: String) {
        guard !fields.isEmpty, !operation.busy else { return }
        let id = recipe?.id
        Task {
            running = action
            defer { running = nil }
            await operation.run(library, session: session, notice: id == nil ? nil : notice) { credential in
                let saved: WebRecipe = try await PullWebAPI.saveGear(credential, resource: "recipes", id: id, fields: fields)
                if let id, saved.id != id { throw PullWebError.invalidResponse }
                return saved
            } apply: { saved in
                recipe = saved
                let form = Fields(saved)
                name = form.name; method = form.method; dose = form.dose; water = form.water
                temperature = form.temperature; source = form.source; text = form.text
                changed(saved)
                gearChanged()
                if id == nil { dismiss() }
            }
        }
    }

    private func delete() {
        guard let recipe, !operation.busy else { return }
        Task {
            running = "delete"
            defer { running = nil }
            await operation.run(library, session: session) { credential in
                try await PullWebAPI.deleteGear(credential, resource: "recipes", id: recipe.id)
            } apply: { _ in
                changed(nil)
                gearChanged()
                dismiss()
            }
        }
    }
}

// MARK: - Shared rows

/// The filter methods (no espresso), as Pull Web offers them.
struct PullMethodPicker: View {
    @Binding var method: String

    var body: some View {
        Picker("Method", selection: $method) {
            ForEach(BrewMethod.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            // A method this app doesn't know yet stays as it is.
            if BrewMethod(rawValue: method) == nil { Text(method).tag(method) }
        }
        .pickerStyle(.menu)
    }
}
#endif
