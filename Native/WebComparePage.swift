#if os(iOS)
import Charts
import SwiftUI

struct WebComparePage: View {
    let library: PullWebLibrary
    let original: WebShot
    @State private var choice: WebShot?
    @State private var pair: [ComparedShot] = []
    @State private var error: String?
    @State private var choosing = false
    @State private var noPrevious = false
    @State private var attempt = 0
    @State private var prefersDrops = true
    @State private var inspected: Double?

    private struct Request: Equatable {
        let session: UUID
        let shotID: String?
        let attempt: Int
    }

    private var request: Request { Request(session: library.sessionID, shotID: choice?.id, attempt: attempt) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error {
                    Text(error).foregroundStyle(Palette.muted)
                    Button("Retry") { attempt += 1 }
                } else if pair.count == 2, choice?.id == nil || pair.last?.id == choice?.id {
                    comparison
                } else if noPrevious && choice == nil {
                    Text("No earlier shot. Choose another shot to compare.").foregroundStyle(Palette.muted)
                } else {
                    ProgressView("Loading comparison…")
                }
            }
            .pullDetailPage(maxWidth: 1050)
        }
        .background(Palette.background)
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Another shot", systemImage: "arrow.left.arrow.right") { choosing = true }
                    .labelStyle(.iconOnly)
                    .help("Another shot")
            }
        }
        .sheet(isPresented: $choosing) {
            WebComparePicker(library: library, original: original, selectedID: pair.last?.id) { other in
                if other.id != choice?.id {
                    error = nil
                    choice = other
                }
                choosing = false
            }
        }
        .task(id: request) { [request, choice] in await load(request, choice: choice) }
    }

    private var comparison: some View {
        let canAlignDrops = pair.allSatisfy { $0.curve?.firstDropsSeconds != nil }
        let atDrops = canAlignDrops && prefersDrops
        let series = pair.map { AlignedShot($0, atDrops: atDrops) }
        let times = series.flatMap { $0.weight.map(\.seconds) + $0.flow.map(\.seconds) }
        let domain = min(0, times.min() ?? 0)...max(1, times.max() ?? 1)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(series) { shot in
                    HStack(spacing: 12) {
                        LineSwatch(other: shot.other)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(shot.label) · \(shot.record.name)").font(.subheadline.weight(.semibold))
                            Text([library.shotDate(shot.record.date), shot.record.durationDs.map { "\(tenths($0)) s" }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Align curves", selection: Binding(
                        get: { atDrops }, set: { prefersDrops = $0 }
                    )) {
                        Text("At first drops").tag(true)
                        Text("At start").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!canAlignDrops)
                    if !canAlignDrops {
                        Text("One of the shots has no first drops, so both start at 0.")
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) {
                            plot(series, domain: domain, atDrops: atDrops, flow: false).frame(minWidth: 320)
                            plot(series, domain: domain, atDrops: atDrops, flow: true).frame(minWidth: 320)
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            plot(series, domain: domain, atDrops: atDrops, flow: false)
                            plot(series, domain: domain, atDrops: atDrops, flow: true)
                        }
                    }
                    Text(readout(series) ?? "Tap or drag across a chart to inspect")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted)
                }
                .padding(.vertical, 4)
            }
            .groupBoxStyle(PullCardStyle())
            .onChange(of: atDrops) { inspected = nil }
            ComparisonMetrics(first: pair[0], second: pair[1])
        }
    }

    @ViewBuilder
    private func plot(_ series: [AlignedShot], domain: ClosedRange<Double>, atDrops: Bool, flow: Bool) -> some View {
        let lines = series.map { PullCurveLine(id: $0.id, label: $0.label, samples: flow ? $0.flow : $0.weight, other: $0.other) }
        let title = flow ? "Flow" : "Weight"
        if lines.contains(where: { !$0.samples.isEmpty }) {
            VStack(alignment: .leading, spacing: 6) {
                PullCurvePlot(title: title, unit: flow ? "g/s" : "g", lines: lines,
                              markers: series.flatMap(\.markers), domain: domain,
                              zeroLabel: atDrops ? "drops" : nil, selection: $inspected, height: flow ? 160 : 190)
                    .accessibilityIdentifier(flow ? "compare-flow" : "compare-weight")
                ForEach(lines.filter(\.samples.isEmpty)) { line in
                    Text("\(line.label) has no usable \(flow ? "flow samples" : "weight curve").")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        } else {
            Text(flow ? "Neither shot has usable flow samples." : "Neither shot has a usable weight curve.")
                .foregroundStyle(Palette.muted)
        }
    }

    private func readout(_ series: [AlignedShot]) -> String? {
        guard let time = inspected else { return nil }
        let values = series.compactMap { shot -> String? in
            let weight = pullCurveValue(shot.weight, at: time).map { "\($0.formatted(.number.precision(.fractionLength(1)))) g" }
            let flow = pullCurveValue(shot.flow, at: time).map { "\($0.formatted(.number.precision(.fractionLength(1)))) g/s" }
            let parts = [weight, flow].compactMap { $0 }
            return parts.isEmpty ? nil : "\(shot.other ? "Other" : "This") \(parts.joined(separator: ", "))"
        }
        return (["\(time.formatted(.number.precision(.fractionLength(1)))) s"] + values).joined(separator: " · ")
    }

    private func load(_ request: Request, choice: WebShot?) async {
        error = nil
        pair = []
        do {
            let result = try await library.withCredential(session: request.session) { credential in
                let other: WebShot?
                if let choice {
                    other = try await PullWebAPI.shot(credential, id: choice.id)
                } else {
                    other = try await previous(credential)
                }
                try Task.checkCancellation()
                guard let other else { return [ComparedShot]() }
                guard other.id != original.id, choice == nil || other.id == choice?.id,
                      !library.deletedShotIDs.contains(other.id) else { throw PullWebError.invalidResponse }
                async let originalCurve = PullWebAPI.curve(credential, id: original.id)
                async let otherCurve = PullWebAPI.curve(credential, id: other.id)
                return try await [
                    ComparedShot(record: original, curve: originalCurve, other: false),
                    ComparedShot(record: other, curve: otherCurve, other: true)
                ]
            }
            guard !Task.isCancelled, self.request == request else { return }
            pair = result
            noPrevious = result.isEmpty
            if result.isEmpty { choosing = true }
        } catch {
            guard !Task.isCancelled, self.request == request else { return }
            self.error = PullWebError.message(error)
        }
    }

    private func previous(_ credential: PullWebCredential) async throws -> WebShot? {
        guard let time = Int64(exactly: original.startedAt ?? original.createdAt) else {
            throw PullWebError.invalidResponse
        }
        let cursor = "\(time):\(original.id)"
        if let beanID = original.bean?.id {
            let same = try await PullWebAPI.comparisonShots(credential, beanID: beanID, before: cursor, limit: 1)
            if let shot = same.shots.first { return shot }
        }
        try Task.checkCancellation()
        return try await PullWebAPI.comparisonShots(credential, beanID: nil, before: cursor, limit: 1).shots.first
    }
}

private struct ComparedShot {
    let record: WebShot
    let curve: WebCurve?
    let other: Bool
    var id: String { record.id }
}

private struct AlignedShot: Identifiable {
    let source: ComparedShot
    let weight: [ShotSample]
    let flow: [ShotSample]
    let firstDrops: Double?
    let stop: Double?
    let goal: Double?
    var id: String { source.id }
    var record: WebShot { source.record }
    var other: Bool { source.other }
    var label: String { other ? "Other shot" : "This shot" }

    /// Pull Web's compare chart: this shot's markers labelled in crema, the
    /// other shot's muted and dotted without labels.
    var markers: [PullCurveMarker] {
        var markers: [PullCurveMarker] = []
        if let firstDrops { markers.append(PullCurveMarker(time: firstDrops, label: other ? nil : "First drops", other: other)) }
        if let stop { markers.append(PullCurveMarker(time: stop, label: other ? nil : "Stop", other: other)) }
        return markers
    }

    init(_ source: ComparedShot, atDrops: Bool) {
        self.source = source
        let offset = atDrops ? source.curve?.firstDropsSeconds ?? 0 : 0
        weight = comparisonWeight(source.curve?.points ?? []).map {
            ShotSample(seconds: $0.seconds - offset, grams: $0.grams)
        }
        flow = comparisonWeight(source.curve?.flowPoints.map {
            ShotSample(seconds: $0.seconds, grams: $0.gramsPerSecond)
        } ?? []).map { ShotSample(seconds: $0.seconds - offset, grams: $0.grams) }
        firstDrops = atDrops ? nil : source.curve?.firstDropsSeconds
        stop = source.curve == nil ? nil : source.record.durationDs.flatMap { $0 > 0 ? Double($0) / 10 - offset : nil }
        goal = source.curve?.goalSeconds(source.record.targetG).map { $0 - offset }
    }
}

struct LineSwatch: View {
    let other: Bool
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 7))
            path.addLine(to: CGPoint(x: 22, y: 7))
        }
        .stroke(other ? Palette.muted : Palette.text, style: .init(lineWidth: 2, dash: other ? [5, 3] : []))
        .frame(width: 22, height: 14)
        .accessibilityHidden(true)
    }
}

/// Pull Web's compare table: the numbers with the difference from this
/// shot to the other, then the setup in words.
private struct ComparisonMetrics: View {
    let first: ComparedShot
    let second: ComparedShot

    private typealias Row = CompareRow
    private typealias Setup = CompareSetup

    var body: some View {
        CompareTable(title: "Shot numbers", noun: "shot", rows: rows, setup: setup)
    }

    private var rows: [Row] {
        let a = first.record, b = second.record
        var rows: [Row] = []
        func number(_ label: String, _ x: Double?, _ y: Double?, _ unit: String, digits: Int = 1) {
            guard x != nil || y != nil else { return }
            let format = { (v: Double) in "\(v.formatted(.number.precision(.fractionLength(digits)))) \(unit)" }
            rows.append(Row(label: label, this: x.map(format) ?? "–", other: y.map(format) ?? "–",
                            change: x.flatMap { x in y.map { difference(x, $0, unit, digits) } } ?? ""))
        }
        number("Time", seconds(a.durationDs), seconds(b.durationDs), "s")
        number("First drops", first.curve?.firstDropsSeconds, second.curve?.firstDropsSeconds, "s")
        number("Drops to stop", dropsToStop(first), dropsToStop(second), "s")
        number("Goal reached", first.curve?.goalSeconds(a.targetG), second.curve?.goalSeconds(b.targetG), "s")
        number("Dose", seconds(a.doseDg), seconds(b.doseDg), "g")
        number("Yield", seconds(a.yieldDg), seconds(b.yieldDg), "g")
        if a.grind?.isEmpty == false || b.grind?.isEmpty == false {
            let x = a.grind.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            let y = b.grind.flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            let sameGrinder = a.grinder?.id == b.grinder?.id
            let change = sameGrinder ? x.flatMap { x in y.map { difference(x, $0, "", 1) } } ?? "" : ""
            rows.append(Row(label: "Grind", this: nonEmpty(a.grind) ?? "–", other: nonEmpty(b.grind) ?? "–",
                            change: change.trimmingCharacters(in: .whitespaces)))
        }
        number("Mean flow", first.curve?.meanFlow, second.curve?.meanFlow, "g/s", digits: 2)
        number("Peak flow", first.curve?.peakFlow, second.curve?.peakFlow, "g/s", digits: 2)
        number("Flow at end", first.curve?.endFlow, second.curve?.endFlow, "g/s", digits: 2)
        number("Boiler", a.boiler?.current, b.boiler?.current, "°C")
        number("Boiler target", a.boiler?.target, b.boiler?.target, "°C")
        return rows
    }

    private var setup: [Setup] {
        let a = first.record, b = second.record
        return [
            Setup(label: "Puck prep", this: prep(a), other: prep(b)),
            Setup(label: "Grinder", this: [a.grinder?.name].compactMap(nonEmpty), other: [b.grinder?.name].compactMap(nonEmpty)),
            Setup(label: "Pre-brew", this: [preBrew(a)].compactMap { $0 }, other: [preBrew(b)].compactMap { $0 }),
            Setup(label: "Bean", this: [a.bean?.name].compactMap(nonEmpty), other: [b.bean?.name].compactMap(nonEmpty))
        ]
        .filter { !$0.this.isEmpty || !$0.other.isEmpty }
    }

    /// From this shot to the other (other − this), as Pull Web: "+2.5 g", "same".
    private func difference(_ this: Double, _ other: Double, _ unit: String, _ digits: Int) -> String {
        let change = other - this
        guard abs(change) >= 0.5 * pow(10, Double(-digits)) else { return "same" }
        let value = abs(change).formatted(.number.precision(.fractionLength(digits)))
        return "\(change > 0 ? "+" : "−")\(value)\(unit.isEmpty ? "" : " \(unit)")"
    }

    private func nonEmpty(_ text: String?) -> String? { text.flatMap { $0.isEmpty ? nil : $0 } }

    private func seconds(_ tenths: Int?) -> Double? { tenths.map { Double($0) / 10 } }

    private func dropsToStop(_ shot: ComparedShot) -> Double? {
        guard let stop = seconds(shot.record.durationDs), let drops = shot.curve?.firstDropsSeconds,
              stop > drops else { return nil }
        return stop - drops
    }

    private func prep(_ shot: WebShot) -> [String] {
        (shot.prep ?? []).map { [$0.name, $0.setting].compactMap(nonEmpty).joined(separator: " ") }
    }

    private func preBrew(_ shot: WebShot) -> String? {
        shot.preBrew.map { "\(shotTime($0.in)) + \(shotTime($0.out)) s" }
    }
}

/// The compare table (shots and brews): the numbers with the change from
/// this one to the other, then the setup in words ("same" when equal).
struct CompareTable: View {
    let title: String
    /// "shot" or "brew", for VoiceOver.
    let noun: String
    let rows: [CompareRow]
    let setup: [CompareSetup]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox(title) {
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 0) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading)
                        header("This", other: false)
                        header("Other", other: true)
                        Text("Change")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.muted)
                    .padding(.bottom, 8)
                    ForEach(rows) { row in
                        Divider().overlay(Palette.divider).gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            Text(row.label).foregroundStyle(Palette.muted).gridColumnAlignment(.leading)
                            Text(row.this)
                            Text(row.other)
                            Text(row.change).foregroundStyle(Palette.muted)
                        }
                        .padding(.vertical, 9)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.label)
                        .accessibilityValue("This \(noun) \(row.this), other \(noun) \(row.other)\(row.change.isEmpty ? "" : ", change \(row.change)")")
                    }
                }
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 6)
            }
            .groupBoxStyle(PullCardStyle())
            if !setup.isEmpty {
                PullSection("Setup") {
                    ForEach(setup) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.label).foregroundStyle(Palette.muted)
                            if item.this == item.other {
                                HStack(alignment: .firstTextBaseline) {
                                    steps(item.this)
                                    Spacer()
                                    Text("same").font(.footnote).foregroundStyle(Palette.muted)
                                }
                            } else {
                                side(item.this, other: false)
                                side(item.other, other: true)
                            }
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func header(_ title: String, other: Bool) -> some View {
        HStack(spacing: 6) {
            LineSwatch(other: other)
            Text(title)
        }
    }

    private func side(_ values: [String], other: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            LineSwatch(other: other)
            steps(values)
        }
    }

    private func steps(_ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if values.isEmpty { Text("–") }
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in Text(value) }
        }
    }
}

private struct WebComparePicker: View {
    let library: PullWebLibrary
    let original: WebShot
    let selectedID: String?
    let choose: (WebShot) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sectionData: [Scope: Page] = [:]
    @State private var loading: Set<Scope> = []
    @State private var errors: [Scope: String] = [:]
    @State private var query = ""

    private enum Scope: String, CaseIterable {
        case same = "Same bean"
        case recent = "Recent"
    }

    private struct Page {
        var shots: [WebShot]
        let next: String?
        let count: Int
    }

    private var scopes: [Scope] { original.bean?.id == nil ? [.recent] : Scope.allCases }

    var body: some View {
        NavigationStack {
            PullForm {
                ForEach(scopes, id: \.self) { scope in section(scope) }
            }
            .navigationTitle("Compare with")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Filter loaded shots by bean or date")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task(id: library.sessionID) {
            sectionData = [:]
            errors = [:]
            loading = []
            let session = library.sessionID
            async let recent: Void = load(.recent, session: session)
            if original.bean?.id != nil { await load(.same, session: session) }
            await recent
        }
    }

    private func section(_ scope: Scope) -> some View {
        let page = sectionData[scope]
        let visible = (page?.shots ?? []).filter {
            !library.deletedShotIDs.contains($0.id) && matches($0)
        }
        return Section(scope.rawValue) {
            ForEach(visible) { shot in
                Button { choose(shot) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(shot.name)
                            Text(library.shotDate(shot.date))
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if let duration = shot.durationDs { Text("\(tenths(duration)) s").font(.footnote) }
                        if shot.id == selectedID { Image(systemName: "checkmark") }
                    }
                }
                .accessibilityAddTraits(shot.id == selectedID ? .isSelected : [])
            }
            if loading.contains(scope) {
                ProgressView()
            } else if let error = errors[scope] {
                Text(error).font(.footnote).foregroundStyle(Palette.muted)
                Button("Retry") { request(scope) }
            } else if page != nil {
                if visible.isEmpty {
                    Text(query.isEmpty ? "No shots in this list." : "No matches in the loaded shots.")
                        .foregroundStyle(Palette.muted)
                }
                if let page, page.next != nil, page.count < 4 {
                    Button("Load older shots") { request(scope) }
                }
            }
        }
    }

    private func matches(_ shot: WebShot) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || shot.name.localizedStandardContains(text) ||
            library.shotDate(shot.date).localizedStandardContains(text) ||
            shot.date.formatted(Date.ISO8601FormatStyle(timeZone: library.shotCalendar.timeZone)
                .year().month().day().dateSeparator(.dash)).contains(text)
    }

    private func request(_ scope: Scope) {
        let session = library.sessionID
        Task { await load(scope, session: session) }
    }

    private func load(_ scope: Scope, session: UUID) async {
        guard library.sessionID == session, !loading.contains(scope) else { return }
        let page = sectionData[scope]
        guard page == nil || (page?.next != nil && (page?.count ?? 0) < 4) else { return }
        loading.insert(scope)
        errors[scope] = nil
        defer { if library.sessionID == session { loading.remove(scope) } }
        do {
            let result = try await library.withCredential(session: session) {
                try await PullWebAPI.comparisonShots($0, beanID: scope == .same ? original.bean?.id : nil,
                                                     before: page?.next, limit: 30)
            }
            guard !Task.isCancelled, library.sessionID == session else { return }
            var known = Set(page?.shots.map(\.id) ?? [])
            let nextShots = result.shots.filter {
                $0.id != original.id && $0.method == "espresso" &&
                    (scope == .same ? $0.bean?.id == original.bean?.id :
                        original.bean?.id == nil || $0.bean?.id != original.bean?.id) &&
                    known.insert($0.id).inserted
            }
            sectionData[scope] = Page(shots: (page?.shots ?? []) + nextShots,
                                      next: result.next == page?.next ? nil : result.next,
                                      count: (page?.count ?? 0) + 1)
        } catch {
            guard !Task.isCancelled, library.sessionID == session else { return }
            errors[scope] = PullWebError.message(error)
        }
    }
}
#endif
