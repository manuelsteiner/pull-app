#if os(iOS)
import SwiftUI

/// Compare for filter brews (Pull Web's brew compare): this brew against
/// the filter brew before it of the same bean, else of any bean, else one
/// picked. The water poured and the pour rate from the start, this brew
/// solid and the other dashed and muted, then the numbers and the setup
/// (BrewCompare). A brew without a curve (typed in) still shows its numbers.
struct WebBrewComparePage: View {
    let library: PullWebLibrary
    let original: WebShot
    @State private var choice: WebShot?
    @State private var pair: [ComparedBrew] = []
    @State private var error: String?
    @State private var choosing = false
    @State private var noPrevious = false
    @State private var attempt = 0
    @State private var inspected: Double?

    private struct Request: Equatable {
        let session: UUID
        let brewID: String?
        let attempt: Int
    }

    private var request: Request { Request(session: library.sessionID, brewID: choice?.id, attempt: attempt) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error {
                    Text(error).foregroundStyle(Palette.muted)
                    Button("Retry") { attempt += 1 }
                } else if pair.count == 2, choice?.id == nil || pair.last?.id == choice?.id {
                    comparison
                } else if noPrevious && choice == nil {
                    Text("No earlier brew. Choose another brew to compare.").foregroundStyle(Palette.muted)
                } else {
                    ProgressView("Loading comparison…")
                }
            }
            .pullDetailPage(maxWidth: 1050)
        }
        .background(Palette.background)
        .environment(\.pullAccent, Palette.straw)
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Another brew", systemImage: "arrow.left.arrow.right") { choosing = true }
                    .labelStyle(.iconOnly)
                    .help("Another brew")
                    .accessibilityIdentifier("brew-compare-another")
            }
        }
        .sheet(isPresented: $choosing) {
            WebBrewComparePicker(library: library, original: original, selectedID: pair.last?.id) { other in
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
        let series = pair.map(PlottedBrew.init)
        let times = series.flatMap { $0.water.map(\.seconds) + $0.rate.map(\.seconds) + [$0.stop].compactMap { $0 } }
        let domain = 0...max(1, times.max() ?? 1)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(series) { brew in
                    HStack(spacing: 12) {
                        LineSwatch(other: brew.other)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(brew.label) · \(brew.record.name)").font(.subheadline.weight(.semibold))
                            Text([library.shotDate(brew.record.date), brew.record.brewer?.name,
                                  brew.record.durationDs.map { BrewCompare.clock(BrewCompare.wholeSeconds($0)) }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) {
                            plot(series, domain: domain, rate: false).frame(minWidth: 320)
                            plot(series, domain: domain, rate: true).frame(minWidth: 320)
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            plot(series, domain: domain, rate: false)
                            plot(series, domain: domain, rate: true)
                        }
                    }
                    Text(readout(series) ?? "Tap or drag across a chart to inspect")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted)
                }
                .padding(.vertical, 4)
            }
            .groupBoxStyle(PullCardStyle())
            CompareTable(title: "Brew numbers", noun: "brew",
                         rows: BrewCompare.rows(pair[0].side, pair[1].side),
                         setup: BrewCompare.setup(pair[0].side, pair[1].side))
        }
    }

    @ViewBuilder
    private func plot(_ series: [PlottedBrew], domain: ClosedRange<Double>, rate: Bool) -> some View {
        let lines = series.map { PullCurveLine(id: $0.id, label: $0.label, samples: rate ? $0.rate : $0.water, other: $0.other) }
        // No pour zones (two sets overlap); the pour rate without the lifts.
        if lines.contains(where: { !$0.samples.isEmpty }) {
            VStack(alignment: .leading, spacing: 6) {
                PullCurvePlot(title: rate ? "Pour rate" : "Water poured", unit: rate ? "g/s" : "g", lines: lines,
                              markers: series.flatMap { $0.markers(taps: !rate) }, domain: domain,
                              selection: $inspected, height: rate ? 160 : 190,
                              timeLabel: { brewClock(Int(($0 * 10).rounded())) }, subject: "brew")
                    .accessibilityIdentifier(rate ? "brew-compare-rate" : "brew-compare-water")
                ForEach(lines.filter(\.samples.isEmpty)) { line in
                    Text("\(line.label) has no \(rate ? "pour rate" : "curve").")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        } else {
            Text(rate ? "Neither brew has a pour rate." : "Neither brew has a curve.")
                .foregroundStyle(Palette.muted)
        }
    }

    private func readout(_ series: [PlottedBrew]) -> String? {
        guard let time = inspected else { return nil }
        let values = series.compactMap { brew -> String? in
            let water = pullCurveValue(brew.water, at: time).map { "\($0.formatted(.number.precision(.fractionLength(1)))) g" }
            let rate = BrewCompare.rate(brew.ratePoints, at: time).map { "\($0.formatted(.number.precision(.fractionLength(1)))) g/s" }
            let parts = [water, rate].compactMap { $0 }
            return parts.isEmpty ? nil : "\(brew.other ? "Other" : "This") \(parts.joined(separator: ", "))"
        }
        return ([brewClock(Int((time * 10).rounded()))] + values).joined(separator: " · ")
    }

    private func load(_ request: Request, choice: WebShot?) async {
        error = nil
        pair = []
        do {
            let result = try await library.withCredential(session: request.session) { credential in
                let otherID: String?
                if let choice {
                    otherID = choice.id
                } else {
                    otherID = try await previous(credential)
                }
                try Task.checkCancellation()
                guard let otherID else { return [ComparedBrew]() }
                async let thisBrew = PullWebAPI.brew(credential, id: original.id)
                async let otherBrew = PullWebAPI.brew(credential, id: otherID)
                async let thisCurve = PullWebAPI.brewCurve(credential, id: original.id)
                async let otherCurve = PullWebAPI.brewCurve(credential, id: otherID)
                let (a, b) = try await (thisBrew, otherBrew)
                guard a.isBrew, b.isBrew, b.id != original.id, b.id == otherID,
                      !library.deletedShotIDs.contains(b.id) else { throw PullWebError.invalidResponse }
                return try await [
                    ComparedBrew(record: a, curve: thisCurve, other: false),
                    ComparedBrew(record: b, curve: otherCurve, other: true)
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

    /// The filter brew before this one of the same bean, else of any bean
    /// (`GET /brews?mode=brew&before=`); nil: none, the picker opens.
    private func previous(_ credential: PullWebCredential) async throws -> String? {
        let me = Self.candidate(original)
        guard let cursor = BrewCompare.cursor(at: me.at, id: original.id) else { throw PullWebError.invalidResponse }
        let deleted = library.deletedShotIDs
        if let beanID = original.bean?.id {
            let same = try await PullWebAPI.brews(credential, mode: .brew, beanID: beanID, before: cursor, limit: 5)
            if let found = BrewCompare.previous(of: me, sameBean: same.brews.map(Self.candidate), any: [],
                                                deleted: deleted) { return found.id }
        }
        try Task.checkCancellation()
        let any = try await PullWebAPI.brews(credential, mode: .brew, before: cursor, limit: 5)
        return BrewCompare.previous(of: me, sameBean: nil, any: any.brews.map(Self.candidate), deleted: deleted)?.id
    }

    static func candidate(_ brew: WebShot) -> BrewCompare.Candidate {
        BrewCompare.Candidate(id: brew.id, isBrew: brew.isBrew, beanID: brew.bean?.id, at: brew.startedAt ?? brew.createdAt)
    }
}

private struct ComparedBrew {
    let record: WebShot
    let curve: WebBrewCurve?
    let other: Bool
    var id: String { record.id }

    var side: BrewCompareSide {
        let b = record
        return BrewCompareSide(
            durationDs: b.durationDs, waterDg: b.waterDg, doseDg: b.doseDg, yieldDg: b.yieldDg, grind: b.grind,
            grinderID: b.grinder?.id, waterTempC: b.waterTempC, bloomWaterDg: curve?.bloom?.waterDg,
            bloomSeconds: curve?.bloom?.s, pours: curve?.pours.flatMap { $0.isEmpty ? nil : $0.count },
            drawdownDs: curve?.drawdownDs, pourRate: curve?.pourRate, peakRate: curve?.peakRate,
            method: BrewMethod.label(b.method), brewer: b.brewer?.name, recipe: b.recipe?.name,
            prep: (b.prep ?? []).map { [$0.name ?? "Unknown tool", $0.setting].filter { !$0.isEmpty }.joined(separator: " ") },
            grinder: b.grinder?.name, kettle: b.kettle.map { $0.name ?? "Unknown kettle" }, bean: b.bean?.name)
    }
}

/// A brew on the compare charts, from 0: the water poured, the pour rate,
/// the stop and the taps.
private struct PlottedBrew: Identifiable {
    let source: ComparedBrew
    let water: [ShotSample]
    let rate: [ShotSample]
    /// The pour rate without the lifts (BrewCompare.withoutLifts).
    let ratePoints: [(seconds: Double, rate: Double)]
    let stop: Double?
    let taps: [(time: Double, label: String)]
    var id: String { source.id }
    var record: WebShot { source.record }
    var other: Bool { source.other }
    var label: String { other ? "Other brew" : "This brew" }

    init(_ source: ComparedBrew) {
        self.source = source
        water = (source.curve?.points ?? []).map { ShotSample(seconds: Double($0.t) / 10, grams: Double($0.w) / 10) }
        ratePoints = BrewCompare.withoutLifts(source.curve?.flowPoints ?? [], peak: source.curve?.peakRate)
        rate = ratePoints.map { ShotSample(seconds: $0.seconds, grams: $0.rate) }
        stop = source.curve == nil ? nil : source.record.durationDs.flatMap { $0 > 0 ? Double($0) / 10 : nil }
        taps = (source.curve?.marks ?? []).map { (Double($0.t) / 10, $0.label) }
    }

    /// The stop on both charts and the taps on the water chart: this brew's
    /// labelled in straw, the other's muted and dotted without labels.
    func markers(taps withTaps: Bool) -> [PullCurveMarker] {
        var markers: [PullCurveMarker] = []
        if withTaps {
            markers += taps.map { PullCurveMarker(time: $0.time, label: other ? nil : $0.label, other: other) }
        }
        if let stop { markers.append(PullCurveMarker(time: stop, label: other ? nil : "Stop", other: other)) }
        return markers
    }
}

/// "Another brew": filter brews of the same bean first, then the rest, with
/// the brewer and the time (m:ss).
private struct WebBrewComparePicker: View {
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
        var brews: [WebShot]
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
            .searchable(text: $query, prompt: "Filter loaded brews by bean, brewer or date")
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
        let visible = (page?.brews ?? []).filter { !library.deletedShotIDs.contains($0.id) && matches($0) }
        return Section(scope.rawValue) {
            ForEach(visible) { brew in
                Button { choose(brew) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(brew.name)
                            Text([library.shotDate(brew.date), brew.brewer?.name].compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if let duration = brew.durationDs {
                            Text(BrewCompare.clock(BrewCompare.wholeSeconds(duration))).font(.footnote.monospacedDigit())
                        }
                        if brew.id == selectedID { Image(systemName: "checkmark") }
                    }
                }
                .accessibilityAddTraits(brew.id == selectedID ? .isSelected : [])
            }
            if loading.contains(scope) {
                ProgressView()
            } else if let error = errors[scope] {
                Text(error).font(.footnote).foregroundStyle(Palette.muted)
                Button("Retry") { request(scope) }
            } else if page != nil {
                if visible.isEmpty {
                    Text(query.isEmpty ? "No brews in this list." : "No matches in the loaded brews.")
                        .foregroundStyle(Palette.muted)
                }
                if let page, page.next != nil, page.count < 4 {
                    Button("Load older brews") { request(scope) }
                }
            }
        }
    }

    private func matches(_ brew: WebShot) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || brew.name.localizedStandardContains(text) ||
            (brew.brewer?.name?.localizedStandardContains(text) ?? false) ||
            library.shotDate(brew.date).localizedStandardContains(text) ||
            brew.date.formatted(Date.ISO8601FormatStyle(timeZone: library.shotCalendar.timeZone)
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
                try await PullWebAPI.brews($0, mode: .brew, beanID: scope == .same ? original.bean?.id : nil,
                                           before: page?.next, limit: 30)
            }
            guard !Task.isCancelled, library.sessionID == session else { return }
            var known = Set(page?.brews.map(\.id) ?? [])
            let next = result.brews.filter {
                $0.id != original.id && $0.isBrew &&
                    (scope == .same ? $0.bean?.id == original.bean?.id :
                        original.bean?.id == nil || $0.bean?.id != original.bean?.id) &&
                    known.insert($0.id).inserted
            }
            sectionData[scope] = Page(brews: (page?.brews ?? []) + next,
                                      next: result.next == page?.next ? nil : result.next,
                                      count: (page?.count ?? 0) + 1)
        } catch {
            guard !Task.isCancelled, library.sessionID == session else { return }
            errors[scope] = PullWebError.message(error)
        }
    }
}
#endif
