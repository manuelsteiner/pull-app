#if os(iOS)
import SwiftUI

/// The Brews tab opens a shot or a brew on its own page.
struct WebHistoryDetail: View {
    let library: PullWebLibrary
    let summary: WebShot
    var embedded = false

    var body: some View {
        if summary.isBrew {
            WebBrewDetail(library: library, summary: summary, embedded: embedded)
        } else {
            WebShotDetail(library: library, summary: summary, embedded: embedded)
        }
    }
}

/// A row's glyph: the drop for a shot, the dripper for a brew.
struct WebHistoryGlyph: View {
    let brew: Bool

    var body: some View {
        if brew {
            BrewGlyph(outline: Palette.muted, drop: Palette.straw, height: 12, weight: 5)
        } else {
            Image("PullTabMark").resizable().frame(width: 12, height: 12).foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
        }
    }
}

/// The Brews tab's one Add action, as Pull Web's: an Espresso · Filter
/// switch at the top of the form, so neither kind looks primary. It starts
/// on the list's filter when one is set, else on the kind of the latest
/// record, else Espresso. Switching starts the other form afresh.
struct WebAddRecord: View {
    let library: PullWebLibrary
    let didSave: (WebShot) -> Void
    @State private var kind: PullMode
    private let session: UUID

    init(library: PullWebLibrary, didSave: @escaping (WebShot) -> Void) {
        self.library = library
        self.didSave = didSave
        session = library.sessionID
        _kind = State(initialValue: library.historyMode
            ?? library.snapshot?.shots.first.map { $0.isBrew ? .brew : .pull } ?? .pull)
    }

    var body: some View {
        switch kind {
        case .pull: WebShotEditor(library: library, shot: nil, session: session, kind: $kind, didSave: didSave)
        case .brew: WebBrewEditor(library: library, brew: nil, session: session, kind: $kind, didSave: didSave)
        }
    }
}

/// Espresso · Filter, the first row of the Add form.
struct WebRecordKindPicker: View {
    @Binding var kind: PullMode

    var body: some View {
        Section {
            Picker("Kind", selection: $kind) {
                ForEach(PullMode.allCases, id: \.self) { Text($0.kindTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("add-kind")
            .sensoryFeedback(.selection, trigger: kind)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }
}

/// A filter brew (design/components.md "Brew page"): the time big, the
/// water, dose and ratio; the poured water and pour rate with the pours
/// shaded and the taps marked; bloom, pours and drawdown; then the recipe
/// as brewed, the setup, the rating and the note.
struct WebBrewDetail: View {
    let library: PullWebLibrary
    let summary: WebShot
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var brew: WebShot?
    @State private var curve: WebBrewCurve?
    @State private var error: String?
    @State private var loading = true
    @State private var attempt = 0
    @State private var editing: EditPresentation?
    @State private var confirmingDelete = false
    @State private var deleting = false
    @State private var deleteError: String?
    @State private var inspected: Double?

    private struct EditPresentation: Identifiable {
        let id = UUID()
        let brew: WebShot
        let session: UUID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if library.credential != nil {
                    let detail = brew ?? summary
                    header(detail)
                    if let deleteError { Text(deleteError).foregroundStyle(Palette.muted) }
                    if deleting { ProgressView("Deleting brew…") }
                    curveCard(detail)
                    details(detail)
                } else {
                    Text("Pair again to view brews.").foregroundStyle(Palette.muted)
                }
            }
            .pullDetailPage(maxWidth: 820)
        }
        .background(Palette.background)
        .environment(\.pullAccent, Palette.straw)
        .navigationTitle("Brew")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let brew, library.credential != nil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Edit", systemImage: "pencil") {
                        editing = EditPresentation(brew: brew, session: library.sessionID)
                    }
                    .labelStyle(.iconOnly)
                    .help("Edit brew")
                    .keyboardShortcut(sizeClass == .regular ? KeyboardShortcut("e", modifiers: .command) : nil)
                    .disabled(library.changingShot)
                    Menu {
                        Button("Delete brew", role: .destructive) { confirmingDelete = true }
                    } label: {
                        Label("Brew actions", systemImage: "ellipsis").labelStyle(.iconOnly)
                    }
                    .disabled(library.changingShot)
                }
            }
        }
        .sheet(item: $editing) { edit in
            WebBrewEditor(library: library, brew: edit.brew, session: edit.session) { brew = $0 }
        }
        .confirmationDialog("Delete this brew?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete brew", role: .destructive, action: delete)
        } message: {
            Text("The brew is removed from history. You can undo your latest deletion in this session.")
        }
        .task(id: LoadID(session: library.sessionID, brew: summary.id, attempt: attempt)) { await load() }
    }

    private func header(_ detail: WebShot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            stats(detail)
            HStack(spacing: 8) {
                Text(library.shotDate(detail.date)).font(.footnote).foregroundStyle(Palette.muted).lineLimit(1)
                Spacer(minLength: 0)
                PullQuickRating(rating: detail.rating) { rating in
                    let session = library.sessionID
                    var patch = WebBrewPatch()
                    patch.rating = .some(rating)
                    let updated = try await library.editBrew(id: detail.id, patch: patch, session: session)
                    if session == library.sessionID, updated.id == summary.id { brew = updated }
                }
            }
            beanCard(detail)
        }
    }

    /// Time (m:ss), water, ratio: labelled columns as on the shot page.
    private func stats(_ detail: WebShot) -> some View {
        var columns: [AnyView] = []
        if let duration = detail.durationDs {
            columns.append(AnyView(BrewTextStat(title: "Time", value: brewClock(duration),
                                                note: (curve?.drawdownDs).map { "drawdown \(brewClock($0))" })))
        }
        if let water = detail.waterDg {
            columns.append(AnyView(BrewTextStat(title: "Water", value: brewWater(water), unit: "g",
                                                note: detail.waterTempC.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) °C" })))
        }
        let ratio = detail.ratio ?? brewRatio(waterDg: detail.waterDg, doseDg: detail.doseDg)
        if let ratio {
            columns.append(AnyView(BrewTextStat(title: "Ratio", value: ratio.formatted(.number.precision(.fractionLength(1))),
                                                lead: "1:", note: detail.doseDg.map { "\(brewGrams($0)) g in" })))
        }
        return HStack(alignment: .top, spacing: 0) {
            ForEach(columns.indices, id: \.self) { index in
                if index > 0 { Palette.line.frame(width: 1).padding(.vertical, 2).padding(.trailing, 14) }
                columns[index].frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func beanCard(_ detail: WebShot) -> some View {
        let row = HStack(spacing: 14) {
            WebBeanArtwork(library: library, beanID: detail.bean?.id, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(detail.name).font(.headline)
                let line = [detail.brewer?.name, BrewMethod.label(detail.method)].compactMap { $0 }.joined(separator: " · ")
                if !line.isEmpty { Text(line).font(.subheadline).foregroundStyle(Palette.muted) }
            }
            Spacer(minLength: 4)
        }
        if let bean = library.snapshot?.beans.first(where: { $0.id == detail.bean?.id }) {
            NavigationLink { WebBeanDetail(library: library, summary: bean) } label: {
                HStack {
                    row
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Palette.dim)
                        .accessibilityHidden(true)
                }
                .padding(12)
                .background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.cardBorder) }
                .contentShape(.rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
        } else {
            row
        }
    }

    private func curveCard(_ detail: WebShot) -> some View {
        GroupBox("Brew curve") {
            VStack(alignment: .leading, spacing: 12) {
                if loading {
                    ProgressView("Loading brew…").padding(.vertical, 6)
                } else if let error {
                    Text(error).foregroundStyle(Palette.muted)
                    Button("Retry") { attempt += 1 }
                } else if let curve {
                    curveSection(curve, duration: detail.durationDs)
                } else {
                    Text("No curve for this brew.").foregroundStyle(Palette.muted)
                }
            }
            .padding(.top, 4)
        }
        .groupBoxStyle(PullCardStyle())
    }

    @ViewBuilder private func curveSection(_ curve: WebBrewCurve, duration: Int?) -> some View {
        let points = curve.points
        let water = points.map { ShotSample(seconds: Double($0.t) / 10, grams: Double($0.w) / 10) }
        let rates = curve.flowPoints.map { ShotSample(seconds: $0.seconds, grams: $0.rate) }
        let end = max(Double(duration ?? 0) / 10, water.last?.seconds ?? 0, 1)
        let bands = (curve.pours ?? []).map { Double($0.startDs) / 10...Double($0.endDs) / 10 }
        let markers = (curve.marks ?? []).map { PullCurveMarker(time: Double($0.t) / 10, label: $0.label) }
        if water.count > 1 {
            PullCurvePlot(title: "Poured water", unit: "g",
                          lines: [PullCurveLine(id: "water", label: "Water", samples: water)],
                          markers: markers, domain: 0...end, selection: $inspected, bands: bands,
                          timeLabel: { brewClock(Int(($0 * 10).rounded())) })
                .accessibilityIdentifier("web-brew-curve")
            if rates.count > 1 {
                PullCurvePlot(title: "Pour rate", unit: "g/s",
                              lines: [PullCurveLine(id: "rate", label: "Pour rate", samples: rates)],
                              markers: markers, domain: 0...end, selection: $inspected, height: 150, bands: bands,
                              timeLabel: { brewClock(Int(($0 * 10).rounded())) })
            }
            Text(readout(water: water, rates: rates) ?? "Tap or drag across a chart to inspect")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Palette.muted)
        } else {
            Text("Too few readings to draw a curve.").foregroundStyle(Palette.muted)
        }
        PullRows {
            if let bloom = curve.bloom {
                LabeledContent("Bloom", value: "\(brewWater(bloom.waterDg)) g · \(brewClock(bloom.s * 10))")
            }
            let pours = curve.pours ?? []
            if !pours.isEmpty {
                LabeledContent("Pours") {
                    VStack(alignment: .trailing, spacing: 3) {
                        ForEach(Array(pours.enumerated()), id: \.offset) { index, pour in
                            Text("\(index + 1). \(brewClock(pour.startDs))–\(brewClock(pour.endDs)) \(Text("to \(brewWater(pour.toDg)) g").foregroundStyle(Palette.muted))")
                                .monospacedDigit()
                        }
                    }
                }
            }
            if let drawdown = curve.drawdownDs { LabeledContent("Drawdown", value: brewClock(drawdown)) }
            rate("Pour rate", curve.pourRate)
            rate("Peak rate", curve.peakRate)
            ForEach(Array((curve.marks ?? []).enumerated()), id: \.offset) { _, mark in
                LabeledContent(mark.label, value: brewClock(mark.t))
            }
        }
        let received = curve.samplesReceived ?? points.count
        Group {
            if let total = curve.samplesTotal, total > received {
                Text("\(received) of \(total) readings · Partial capture")
            } else {
                Text("\(received) readings")
            }
        }
        .font(.footnote).foregroundStyle(Palette.muted)
    }

    @ViewBuilder private func rate(_ title: String, _ value: Double?) -> some View {
        if let value { LabeledContent(title, value: "\(value.formatted(.number.precision(.fractionLength(1)))) g/s") }
    }

    private func readout(water: [ShotSample], rates: [ShotSample]) -> String? {
        guard let time = inspected else { return nil }
        var parts = [brewClock(Int((time * 10).rounded()))]
        if let grams = pullCurveValue(water, at: time) { parts.append("\(grams.formatted(.number.precision(.fractionLength(1)))) g") }
        if let rate = pullCurveValue(rates, at: time) { parts.append("\(rate.formatted(.number.precision(.fractionLength(1)))) g/s") }
        return parts.joined(separator: " · ")
    }

    private func details(_ brew: WebShot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PullSection("Setup") {
                if let brewer = brew.brewer?.name { LabeledContent("Brewer", value: brewer) }
                if let method = BrewMethod.label(brew.method) { LabeledContent("Method", value: method) }
                if let dose = brew.doseDg { LabeledContent("Coffee", value: "\(brewGrams(dose)) g") }
                if let water = brew.waterDg { LabeledContent("Water", value: "\(brewWater(water)) g") }
                if let yield = brew.yieldDg { LabeledContent("In the cup", value: "\(brewGrams(yield)) g") }
                if let temp = brew.waterTempC {
                    LabeledContent("Water temperature", value: "\(temp.formatted(.number.precision(.fractionLength(0...1)))) °C")
                }
                if let kettle = brew.kettle { LabeledContent("Kettle", value: kettle.name ?? "Unknown kettle") }
                if let grind = brew.grind, !grind.isEmpty {
                    LabeledContent("Grind") {
                        Text("\(grind)\(Text(brew.grinder?.name.map { " · \($0)" } ?? "").foregroundStyle(Palette.muted))")
                    }
                } else if let grinder = brew.grinder?.name {
                    LabeledContent("Grinder", value: grinder)
                }
                if let prep = brew.prep, !prep.isEmpty {
                    LabeledContent("Prep") {
                        VStack(alignment: .trailing, spacing: 3) {
                            ForEach(Array(prep.enumerated()), id: \.offset) { _, step in
                                Text("\(step.name ?? "Unknown tool")\(Text(step.setting.isEmpty ? "" : " \(step.setting)").foregroundStyle(Palette.muted))")
                            }
                        }
                    }
                }
                LabeledContent("Source", value: brew.sourceLabel)
            }
            if let text = brew.recipeText, !text.isEmpty {
                GroupBox(brew.recipe?.name.map { "Recipe: \($0)" } ?? "Recipe as brewed") {
                    Text(text).font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
                        .textSelection(.enabled)
                }
                .groupBoxStyle(PullCardStyle())
            }
            if let note = brew.note, !note.isEmpty {
                GroupBox("Note") { Text(note).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2) }
                    .groupBoxStyle(PullCardStyle())
            }
        }
    }

    private func delete() {
        guard let brew, !library.changingShot else { return }
        let session = library.sessionID
        deleting = true
        deleteError = nil
        Task {
            defer { deleting = false }
            do {
                try await library.deleteShot(brew, session: session)
                if !embedded { dismiss() }
            } catch {
                if session == library.sessionID { deleteError = PullWebError.message(error) }
            }
        }
    }

    private struct LoadID: Hashable {
        let session: UUID
        let brew: String
        let attempt: Int
    }

    private func load() async {
        guard let credential = library.credential else { return }
        let session = library.sessionID
        loading = true
        brew = nil
        curve = nil
        error = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            let detail = try await PullWebAPI.brew(credential, id: summary.id)
            guard !Task.isCancelled, library.sessionID == session else { return }
            brew = detail
            let result = try await PullWebAPI.brewCurve(credential, id: summary.id)
            if !Task.isCancelled, library.sessionID == session { curve = result }
        } catch {
            guard !Task.isCancelled, library.sessionID == session else { return }
            if !library.handleRevocation(error, credential: credential) {
                self.error = PullWebError.message(error)
            }
        }
    }
}

/// A labelled column like PullStat, for values that aren't one number (m:ss).
struct BrewTextStat: View {
    let title: String
    let value: String
    var unit: String? = nil
    var lead: String? = nil
    var note: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let lead { Text(lead).font(.system(size: 17)).foregroundStyle(Palette.muted) }
                Text(value).font(.system(size: 34).monospacedDigit()).tracking(-0.7)
                if let unit { Text(unit).font(.system(size: 15)).foregroundStyle(Palette.muted) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(note ?? " ").font(.caption).foregroundStyle(Palette.dim).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Edit a filter brew (`PATCH /brews/{id}`): a missing key leaves a field,
/// null clears it.
struct WebBrewEditor: View {
    let library: PullWebLibrary
    /// Nil on the Add form: a filter brew typed in, saved with `POST /brews`.
    let brew: WebShot?
    let session: UUID
    /// The Add form's Espresso · Filter switch; nil when editing.
    var kind: Binding<PullMode>?
    let didSave: (WebShot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var duration = ""
    @State private var date = Date.now
    @State private var newID = String((0..<15).compactMap { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement() })
    /// The fields the server's carry-over filled, so the next one may change them.
    @State private var carried: [String: String] = [:]
    @State private var beanID: String?
    @State private var brewerID: String?
    @State private var dose: String
    @State private var water: String
    /// "In the cup": the beverage weight, less than the water poured.
    @State private var yield: String
    @State private var temperature: String
    @State private var grind: String
    @State private var grinderID: String?
    @State private var kettleID: String?
    @State private var recipeID: String?
    @State private var recipeText: String
    @State private var prep: [WebShot.Prep]
    @State private var rating: Int?
    @State private var note: String
    @State private var brewers: [WebBrewer] = []
    @State private var recipes: [WebRecipe] = []
    @State private var tools: [WebPrepTool] = []
    @State private var grinders: [WebSettingsRoster.Entry] = []
    @State private var kettles: [WebKettle] = []
    @State private var saving = false
    @State private var error: String?

    init(library: PullWebLibrary, brew: WebShot?, session: UUID, kind: Binding<PullMode>? = nil,
         didSave: @escaping (WebShot) -> Void) {
        self.library = library
        self.brew = brew
        self.session = session
        self.kind = kind
        self.didSave = didSave
        _beanID = State(initialValue: brew?.bean?.id)
        _brewerID = State(initialValue: brew?.brewer?.id)
        _dose = State(initialValue: brew?.doseDg.map(tenths) ?? "")
        _water = State(initialValue: brew?.waterDg.map(tenths) ?? "")
        _yield = State(initialValue: brew?.yieldDg.map(tenths) ?? "")
        _temperature = State(initialValue: Self.celsius(brew?.waterTempC))
        _grind = State(initialValue: brew?.grind ?? "")
        _grinderID = State(initialValue: brew?.grinder?.id)
        _kettleID = State(initialValue: brew?.kettle?.id)
        _recipeID = State(initialValue: brew?.recipe?.id)
        _recipeText = State(initialValue: brew?.recipeText ?? "")
        _prep = State(initialValue: brew?.prep ?? [])
        _rating = State(initialValue: brew?.rating)
        _note = State(initialValue: brew?.note ?? "")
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
                if let error { Text(error).foregroundStyle(Palette.amber) }
                Section("Brew") {
                    Picker("Bean", selection: $beanID) {
                        Text("No bean").tag(nil as String?)
                        if let brew, let current = brew.bean?.id, !beans.contains(where: { $0.id == current }) {
                            Text(brew.name).tag(Optional(current))
                        }
                        ForEach(beans) { bean in Text(bean.name).tag(Optional(bean.id)) }
                    }
                    Picker("Brewer", selection: $brewerID) {
                        Text("No brewer").tag(nil as String?)
                        if let current = brew?.brewer, !brewers.contains(where: { $0.id == current.id }) {
                            Text(current.name ?? "Unknown brewer").tag(Optional(current.id))
                        }
                        ForEach(brewChoices(brewers, selected: brew?.brewer?.id, id: \.id, archived: { $0.archivedAt != nil })) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    numericField("Coffee", unit: "g", text: $dose)
                    numericField("Water", unit: "g", text: $water)
                    numericField("In the cup", unit: "g", text: $yield, identifier: "brew-edit-yield")
                    numericField("Water temperature", unit: "°C", text: $temperature)
                    // No kettles on the server and none on the brew: no row.
                    if !kettles.isEmpty || brew?.kettle != nil {
                        Picker("Kettle", selection: $kettleID) {
                            Text("No kettle").tag(nil as String?)
                            if let current = brew?.kettle, !kettles.contains(where: { $0.id == current.id }) {
                                Text(current.name ?? "Unknown kettle").tag(Optional(current.id))
                            }
                            ForEach(brewChoices(kettles, selected: brew?.kettle?.id, id: \.id, archived: { $0.archivedAt != nil })) {
                                Text($0.name).tag(Optional($0.id))
                            }
                        }
                    }
                    PullFieldRow(title: "Grind", text: $grind, prompt: "Not set")
                }
                if brew == nil {
                    Section {
                        PullFieldRow(title: "Time", text: $duration, prompt: "3:30", identifier: "brew-add-duration")
                            .keyboardType(.numbersAndPunctuation)
                        DatePicker("Brewed at", selection: $date, in: ...Date.now)
                    } header: {
                        Text("Timing")
                    } footer: {
                        Text("Minutes and seconds, as the timer showed.")
                    }
                }
                Section("Equipment") {
                    Picker("Grinder", selection: $grinderID) {
                        Text("No grinder").tag(nil as String?)
                        if let original = brew?.grinder, !grinders.contains(where: { $0.id == original.id }) {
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
                        }
                    }
                    // Brew forms offer filter and both; tools this brew uses stay.
                    let available = WebPrepTool.offered(tools, in: .brew, using: prep.map(\.toolId))
                        .filter { tool in !prep.contains { $0.toolId == tool.id } }
                    if !available.isEmpty {
                        Menu("Add prep tool") {
                            ForEach(available) { tool in
                                Button(tool.name) {
                                    prep.append(.init(toolId: tool.id, setting: tool.setting ?? "", name: tool.name))
                                }
                            }
                        }
                    }
                }
                Section {
                    Picker("Recipe", selection: $recipeID) {
                        Text("No recipe").tag(nil as String?)
                        if let current = brew?.recipe, !recipes.contains(where: { $0.id == current.id }) {
                            Text(current.name ?? "Unknown recipe").tag(Optional(current.id))
                        }
                        ForEach(brewChoices(recipes, selected: brew?.recipe?.id, id: \.id, archived: { $0.archivedAt != nil })) {
                            Text($0.name).tag(Optional($0.id))
                        }
                    }
                    TextField("Recipe as brewed", text: $recipeText, axis: .vertical)
                        .lineLimit(4...12)
                        .font(.callout.monospaced())
                } header: {
                    Text("Recipe")
                } footer: {
                    Text("A line that starts with a time is a step: “0:45 to 150 g, slow spiral”. “to N g” is the weight to reach.")
                }
                Section("Tasting") {
                    PullDropRatingRow(rating: $rating)
                    TextField("Note", text: $note, prompt: Text("Tasting notes"), axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(brew == nil ? "Add filter brew" : "Edit brew")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView().accessibilityLabel("Saving brew") }
                    else {
                        Button("Save", action: save).keyboardShortcut(.defaultAction)
                            .disabled(brew == nil && (brewerID == nil || duration.trimmingCharacters(in: .whitespaces).isEmpty))
                    }
                }
            }
            .onChange(of: recipeID) { _, id in
                // Picking a recipe copies its text; the field stays editable.
                if let recipe = recipes.first(where: { $0.id == id }) { recipeText = recipe.text ?? "" }
            }
        }
        .interactiveDismissDisabled(saving)
        .task {
            await loadEquipment()
            if brew == nil { await carryOver() }
        }
        .onChange(of: beanID) { if brew == nil { Task { await carryOver() } } }
        .onChange(of: brewerID) { if brew == nil { Task { await carryOver() } } }
    }

    /// On the Add form, what the next brew with this bag and brewer starts
    /// from (`GET /brews/defaults`): fills the fields still empty, or still
    /// holding the last carry-over, as the server would on save. A field
    /// the user changed stays.
    private func carryOver() async {
        guard brew == nil, session == library.sessionID, let credential = library.credential,
              let d = try? await PullWebAPI.brewDefaults(credential, beanID: beanID, brewerID: brewerID),
              !Task.isCancelled, session == library.sessionID else { return }
        func fill(_ key: String, _ field: inout String, _ value: String?) {
            guard field.isEmpty || carried[key] == field else { return }
            field = value ?? ""
            carried[key] = field
        }
        if brewerID == nil, let id = d.brewerId, brewers.contains(where: { $0.id == id && $0.archivedAt == nil }) {
            brewerID = id
        }
        fill("dose", &dose, d.doseDg.map(tenths))
        fill("water", &water, d.waterDg.map(tenths))
        fill("temperature", &temperature,
             BrewWater.carried(d.waterTempC, remembered: BrewWater.remembered).map { Self.celsius($0) })
        fill("grind", &grind, d.grind)
        if kettleID == nil || carried["kettle"] == kettleID {
            kettleID = d.kettleId.flatMap { id in kettles.contains { $0.id == id && $0.archivedAt == nil } ? id : nil }
            carried["kettle"] = kettleID ?? ""
        }
        if grinderID == nil || carried["grinder"] == grinderID {
            grinderID = d.grinderId.flatMap { id in grinders.contains { $0.id == id } ? id : nil }
            carried["grinder"] = grinderID ?? ""
        }
        let carriedPrep = prep.map { "\($0.toolId)=\($0.setting)" }.joined(separator: ",")
        if prep.isEmpty || carried["prep"] == carriedPrep {
            prep = (d.prep ?? []).map { step in
                .init(toolId: step.toolId, setting: step.setting ?? "",
                      name: step.name ?? tools.first { $0.id == step.toolId }?.name)
            }
            carried["prep"] = prep.map { "\($0.toolId)=\($0.setting)" }.joined(separator: ",")
        }
    }

    private func numericField(_ title: String, unit: String, text: Binding<String>, identifier: String? = nil) -> some View {
        PullFieldRow(title: title, text: text, prompt: "Not set", unit: unit, identifier: identifier).keyboardType(.decimalPad)
    }

    private func loadEquipment() async {
        guard session == library.sessionID, let credential = library.credential else { return }
        async let brewerList = try? PullWebAPI.brewers(credential)
        async let recipeList = try? PullWebAPI.recipes(credential)
        async let toolList = try? PullWebAPI.prepTools(credential)
        async let grinderList: WebSettingsRoster? = try? PullWebAPI.settingsValue(credential, path: ["grinders"])
        async let kettleList = try? PullWebAPI.kettles(credential)
        let (b, r, t, g, k) = await (brewerList, recipeList, toolList, grinderList, kettleList)
        guard !Task.isCancelled, session == library.sessionID else { return }
        kettles = k ?? []
        brewers = b ?? []
        recipes = r ?? []
        tools = t ?? []
        grinders = (g?.grinders ?? []).filter { $0.archivedAt == nil || $0.id == brew?.grinder?.id }
        if b == nil || t == nil { error = "Brewers and prep tools could not be loaded." }
    }

    private func patch(_ brew: WebShot) throws -> WebBrewPatch {
        var change = WebBrewPatch()
        if beanID != brew.bean?.id { change.beanId = .some(beanID) }
        if brewerID != brew.brewer?.id {
            change.brewerId = .some(brewerID)
            if let method = brewers.first(where: { $0.id == brewerID })?.method { change.method = method }
        }
        if dose != (brew.doseDg.map(tenths) ?? "") { change.doseDg = .some(try recipeTenths(dose, range: 1...2000, label: "Coffee")) }
        if water != (brew.waterDg.map(tenths) ?? "") { change.waterDg = .some(try recipeTenths(water, range: 1...50000, label: "Water")) }
        if yield != (brew.yieldDg.map(tenths) ?? "") { change.yieldDg = .some(try recipeTenths(yield, range: 1...50000, label: "In the cup")) }
        if temperature != Self.celsius(brew.waterTempC) {
            change.waterTempC = .some(try recipeTenths(temperature, range: 0...1000, label: "Water temperature").map { Double($0) / 10 })
        }
        if grind != (brew.grind ?? "") { change.grind = grind }
        if grinderID != brew.grinder?.id { change.grinderId = .some(grinderID) }
        if kettleID != brew.kettle?.id { change.kettleId = .some(kettleID) }
        if recipeID != brew.recipe?.id { change.recipeId = .some(recipeID) }
        if recipeText != (brew.recipeText ?? "") { change.recipeText = recipeText }
        if prep != (brew.prep ?? []) { change.prep = prep.map { .init(toolId: $0.toolId, setting: $0.setting) } }
        if rating != brew.rating { change.rating = .some(rating) }
        if note != (brew.note ?? "") { change.note = note }
        return change
    }

    /// The Add form as a `POST /brews` body. Empty fields are left out, so
    /// the server's carry-over fills them, as for a brew from Brew mode.
    private func typed() throws -> OwnedBrew {
        guard let brewerID, let brewer = brewers.first(where: { $0.id == brewerID }) else {
            throw RecipeInputError("Choose a brewer.")
        }
        guard let time = brewClockInput(duration), time <= 36000 else {
            throw RecipeInputError("Enter the brew time as minutes and seconds, like 3:30, up to 60 minutes.")
        }
        var new = OwnedBrew(id: newID, startedAt: Int(date.timeIntervalSince1970), durationDs: time)
        new.method = brewer.method
        new.brewerId = brewerID
        new.beanId = beanID
        new.doseDg = try recipeTenths(dose, range: 1...2000, label: "Coffee")
        new.waterDg = try recipeTenths(water, range: 1...50000, label: "Water")
        new.yieldDg = try recipeTenths(yield, range: 1...50000, label: "In the cup")
        new.waterTempC = try recipeTenths(temperature, range: 0...1000, label: "Water temperature").map { Double($0) / 10 }
        new.grinderId = grinderID
        new.kettleId = kettleID
        new.noKettle = kettleID == nil && !kettles.isEmpty ? true : nil
        new.grind = grind.isEmpty ? nil : grind
        new.recipeId = recipeID
        new.recipeText = recipeText.isEmpty ? nil : recipeText
        new.prep = prep.isEmpty ? nil : prep.map { WebPrepStep(toolId: $0.toolId, setting: $0.setting.isEmpty ? nil : $0.setting) }
        new.rating = rating
        new.note = note.isEmpty ? nil : note
        return new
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
                if let brew {
                    let change = try patch(brew)
                    guard !change.isEmpty else { dismiss(); return }
                    saved = try await library.editBrew(id: brew.id, patch: change, session: session)
                } else {
                    saved = try await library.addTypedBrew(try typed(), session: session)
                }
                didSave(saved)
                dismiss()
            } catch is CancellationError {
                dismiss()
            } catch let error as RecipeInputError {
                self.error = error.localizedDescription
            } catch PullWebError.status(404) where brew == nil, PullWebError.status(405) where brew == nil {
                error = "This Pull Web server does not take filter brews yet."
            } catch PullWebError.status(400) {
                error = "Pull Web rejected these values. Check the form and try again."
            } catch {
                self.error = PullWebError.message(error)
            }
        }
    }
}
#endif
