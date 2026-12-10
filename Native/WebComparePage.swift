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
            .padding(24)
            .frame(maxWidth: 1050, alignment: .leading)
            .frame(maxWidth: .infinity)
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
            ForEach(series) { shot in
                HStack {
                    LineSwatch(other: shot.other)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(shot.label) · \(shot.record.name)").font(.subheadline.weight(.semibold))
                        Text(library.shotDate(shot.record.date))
                            .font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Picker("Align curves", selection: Binding(
                get: { atDrops }, set: { prefersDrops = $0 }
            )) {
                Text("At first drops").tag(true).disabled(!canAlignDrops)
                Text("At start").tag(false)
            }
            .pickerStyle(.segmented)
            .disabled(!canAlignDrops)
            if !canAlignDrops {
                Text("First drops are unavailable for one or both shots. Both are aligned at the start.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    ComparisonPlot(series: series, domain: domain, atDrops: atDrops, showFlow: false)
                        .frame(minWidth: 320)
                    ComparisonPlot(series: series, domain: domain, atDrops: atDrops, showFlow: true)
                        .frame(minWidth: 320)
                }
                VStack(alignment: .leading, spacing: 18) {
                    ComparisonPlot(series: series, domain: domain, atDrops: atDrops, showFlow: false)
                    ComparisonPlot(series: series, domain: domain, atDrops: atDrops, showFlow: true)
                }
            }
            .id(atDrops)
            ComparisonMetrics(first: pair[0], second: pair[1])
        }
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

private struct LineSwatch: View {
    let other: Bool
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 7))
            path.addLine(to: CGPoint(x: 26, y: 7))
        }
        .stroke(other ? Palette.muted : Palette.text, style: .init(lineWidth: 2, dash: other ? [5, 3] : []))
        .frame(width: 26, height: 14)
        .accessibilityHidden(true)
    }
}

private struct ComparisonPlot: View {
    let series: [AlignedShot]
    let domain: ClosedRange<Double>
    let atDrops: Bool
    let showFlow: Bool
    @State private var selection: Double?
    @State private var hover: Double?

    private var title: String { showFlow ? "Flow (g/s)" : "Weight (g)" }
    private func samples(_ shot: AlignedShot) -> [ShotSample] { showFlow ? shot.flow : shot.weight }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if series.contains(where: { !samples($0).isEmpty }) {
                plot
                if let time = hover ?? selection {
                    Text(readout(time)).font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted)
                }
            } else {
                Text(showFlow ? "Neither shot has usable flow samples." : "Neither shot has a usable weight curve.")
                    .foregroundStyle(Palette.muted)
            }
            ForEach(series.filter { samples($0).isEmpty }) { shot in
                if series.contains(where: { !samples($0).isEmpty }) {
                    Text("\(shot.label) has no usable \(showFlow ? "flow samples" : "weight curve").")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var plot: some View {
        Chart {
            ForEach(Array(series.reversed())) { shot in
                ForEach(Array(chartSegments(samples(shot), time: \.seconds).enumerated()), id: \.offset) { index, segment in
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                        LineMark(x: .value("Time", sample.seconds), y: .value(title, sample.grams),
                                 series: .value("Shot", "\(shot.id)-\(index)"))
                            .lineStyle(.init(lineWidth: 2, dash: shot.other ? [5, 3] : []))
                            .foregroundStyle(shot.other ? Palette.muted : Palette.text)
                            .accessibilityLabel(shot.label)
                    }
                }
                if let first = shot.firstDrops, domain.contains(first) {
                    marker(first, "First drops", shot: shot)
                }
                if let stop = shot.stop, domain.contains(stop) {
                    marker(stop, "Stop", shot: shot)
                }
                if let goal = shot.goal, domain.contains(goal), let target = shot.record.targetG {
                    marker(goal, "Goal \(target) g", shot: shot)
                }
            }
            if atDrops {
                RuleMark(x: .value("First drops", 0))
                    .foregroundStyle(Palette.muted)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text("First drops").font(.caption2)
                    }
            }
            if let time = hover ?? selection {
                RuleMark(x: .value("Inspection", time)).foregroundStyle(Palette.line)
            }
        }
        .chartXScale(domain: domain)
        .chartXAxisLabel(atDrops ? "Seconds from first drops" : "Seconds from start")
        .chartXSelection(value: $selection)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear.onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        guard let frame = proxy.plotFrame else { return }
                        let bounds = geometry[frame]
                        hover = bounds.contains(point) ? proxy.value(atX: point.x - bounds.minX) : nil
                    case .ended: hover = nil
                    }
                }
            }
        }
        .frame(height: 220)
        .accessibilityIdentifier(showFlow ? "compare-flow" : "compare-weight")
    }

    private func marker(_ time: Double, _ title: String, shot: AlignedShot) -> some ChartContent {
        RuleMark(x: .value("\(shot.label) \(title)", time))
            .lineStyle(.init(lineWidth: 1, dash: shot.other ? [4, 3] : [1, 2]))
            .foregroundStyle(shot.other ? Palette.muted : Palette.text)
            .annotation(position: shot.other ? .bottom : .top,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(shot.other ? Palette.muted : Palette.text)
                    .offset(y: shot.other ? -18 : 0)
                    .accessibilityLabel("\(shot.label) \(title)")
            }
    }

    private func readout(_ time: Double) -> String {
        let elapsed = time.formatted(.number.precision(.fractionLength(1)))
        let values = series.compactMap { shot -> String? in
            let segments = chartSegments(samples(shot), time: \.seconds)
            guard let points = segments.first(where: { segment in
                guard let first = segment.first, let last = segment.last else { return false }
                return (first.seconds...last.seconds).contains(time)
            }), let point = points.min(by: { abs($0.seconds - time) < abs($1.seconds - time) }) else { return nil }
            let value = point.grams.formatted(.number.precision(.fractionLength(1)))
            return "\(shot.label) \(value) \(showFlow ? "g/s" : "g")"
        }
        return (["\(elapsed) s"] + values).joined(separator: " · ")
    }
}

private struct ComparisonMetrics: View {
    let first: ComparedShot
    let second: ComparedShot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shot numbers").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Measure")
                    Text("This shot")
                    Text("Other shot")
                    Text("Change")
                }
                .fontWeight(.semibold)
                number("Time", seconds(first.record.durationDs), seconds(second.record.durationDs), "s")
                number("First drops", first.curve?.firstDropsSeconds, second.curve?.firstDropsSeconds, "s")
                number("Drops to stop", dropsToStop(first), dropsToStop(second), "s")
                number("Goal reached", first.curve?.goalSeconds(first.record.targetG),
                       second.curve?.goalSeconds(second.record.targetG), "s")
                number("Dose", seconds(first.record.doseDg), seconds(second.record.doseDg), "g")
                number("Yield", seconds(first.record.yieldDg), seconds(second.record.yieldDg), "g")
                number("Mean flow", first.curve?.meanFlow, second.curve?.meanFlow, "g/s")
                number("Peak flow", first.curve?.peakFlow, second.curve?.peakFlow, "g/s")
                number("Flow at end", first.curve?.endFlow, second.curve?.endFlow, "g/s")
                number("Boiler", first.record.boiler?.current, second.record.boiler?.current, "°C")
                number("Boiler target", first.record.boiler?.target, second.record.boiler?.target, "°C")
                words("Grinder", first.record.grinder?.name, second.record.grinder?.name)
                words("Grind", first.record.grind, second.record.grind)
                words("Pre-brew", preBrew(first.record), preBrew(second.record))
                words("Puck prep", prep(first.record), prep(second.record))
            }
            .font(.footnote.monospacedDigit())
        }
    }

    private func seconds(_ tenths: Int?) -> Double? { tenths.map { Double($0) / 10 } }

    private func dropsToStop(_ shot: ComparedShot) -> Double? {
        guard let stop = seconds(shot.record.durationDs), let drops = shot.curve?.firstDropsSeconds,
              stop > drops else { return nil }
        return stop - drops
    }

    private func prep(_ shot: WebShot) -> String? {
        shot.prep?.map { [$0.name, $0.setting].compactMap { $0 }.joined(separator: " ") }
            .joined(separator: " → ")
    }

    private func preBrew(_ shot: WebShot) -> String? {
        shot.preBrew.map { "\(shotTime($0.in)) + \(shotTime($0.out)) s" }
    }

    @ViewBuilder private func number(_ label: String, _ a: Double?, _ b: Double?, _ unit: String) -> some View {
        if a != nil || b != nil {
            let digits = unit == "g/s" ? 2 : 1
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(digits))
            GridRow {
                Text(label)
                Text(a.map { "\($0.formatted(format)) \(unit)" } ?? "—")
                Text(b.map { "\($0.formatted(format)) \(unit)" } ?? "—")
                if let a, let b {
                    Text((b - a).formatted(format.sign(strategy: .always(includingZero: false))))
                        .foregroundStyle(Palette.muted)
                } else { Text("—").foregroundStyle(Palette.muted) }
            }
        }
    }

    @ViewBuilder private func words(_ label: String, _ a: String?, _ b: String?) -> some View {
        if a?.isEmpty == false || b?.isEmpty == false {
            GridRow {
                Text(label)
                Text(a.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                Text(b.flatMap { $0.isEmpty ? nil : $0 } ?? "—")
                Text("")
            }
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
            List {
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
