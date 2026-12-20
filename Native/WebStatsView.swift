#if os(iOS)
import Charts
import SwiftUI

/// Stats across every bag, as Pull Web's Stats page (`pull-ui/src/app/stats.rs`):
/// the headline numbers, shots per week or month, when you pull, rating and
/// flow by bean age, and the beans with the most shots; then the same for
/// filter brews, with brewers, methods and recipes. Bars are muted, the
/// current week (or the best age) in the text colour, as on the web.
struct WebStatsView: View {
    let library: PullWebLibrary

    private enum Range: String, CaseIterable, Identifiable {
        case days30 = "30", days90 = "90", year = "365", all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .days30: "30 days"
            case .days90: "90 days"
            case .year: "Year"
            case .all: "All"
            }
        }
        var days: Int? { Int(rawValue) }
    }

    @AppStorage("statsRange") private var range = Range.days90
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stats: WebStats?
    @State private var loadedRange: Range?
    @State private var error: String?
    @State private var grown = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Range", selection: $range) {
                    ForEach(Range.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if let error, stats == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).foregroundStyle(Palette.muted)
                        Button("Retry") { Task { await load() } }
                    }
                } else if let stats {
                    let brews = stats.filter?.summary.brews ?? 0
                    if stats.summary.shots == 0 && brews == 0 {
                        empty
                    } else {
                        if stats.summary.shots > 0 {
                            if brews > 0 { kindHeader(brew: false).padding(.top, 2) }
                            content(stats)
                        }
                        if let filter = stats.filter, brews > 0 { brewSection(filter) }
                    }
                } else {
                    ProgressView("Loading stats…").frame(maxWidth: .infinity).padding(.vertical, 40)
                }
            }
            .pullDetailPage(maxWidth: 820)
        }
        .background(Palette.background)
        .refreshable { await load() }
        .libraryToolbarTitle("Stats")
        .task(id: TaskKey(range: range, session: library.sessionID, revision: library.snapshot?.shots.first?.id)) {
            await load()
        }
    }

    private struct TaskKey: Equatable {
        let range: Range
        let session: UUID
        let revision: String?
    }

    private func load() async {
        guard let credential = library.credential else { return }
        let wanted = range
        do {
            let result = try await PullWebAPI.stats(credential, days: wanted.days)
            guard !Task.isCancelled, wanted == range else { return }
            withAnimation(.smooth(duration: 0.35)) {
                stats = result
                loadedRange = wanted
                error = nil
            }
            if !grown {
                // The bars rise once, from the baseline, the first time they show.
                if reduceMotion { grown = true } else { withAnimation(.smooth(duration: 0.6).delay(0.05)) { grown = true } }
            }
        } catch {
            if !Task.isCancelled { self.error = PullWebError.message(error) }
        }
    }

    // MARK: - Empty

    private var empty: some View {
        VStack(spacing: 4) {
            PullEmptyState(kind: .cup, title: range == .all ? "Nothing yet" : "Nothing in the last \(range.title.lowercased())",
                           message: range == .all ? "Pull a shot or brew one, and the numbers start here." : "Earlier shots and brews are still there.")
            if range != .all {
                Button("Show all") { range = .all }
                    .pullGlassButton()
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Content

    @ViewBuilder private func content(_ stats: WebStats) -> some View {
        kpis(stats)
        GroupBox { periodChart(monthly: stats.period == "month", stats.periods.map { ($0.start, $0.shots) }, .shots) } label: {
            Text(stats.period == "month" ? "Shots per month" : "Shots per week")
        }
        .groupBoxStyle(PullCardStyle())
        GroupBox { hourChart(stats.hours, .shots) } label: {
            chartTitle("When you pull", sub: "most around \(String(format: "%02d", peakHour(stats.hours))):00")
        }
        .groupBoxStyle(PullCardStyle())
        ratingByAge(stats)
        flowByAge(stats)
        beans(stats)
    }

    private func chartTitle(_ title: String, sub: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
            if let sub { Text(sub).font(.subheadline).fontWeight(.regular).foregroundStyle(Palette.dim) }
        }
    }

    // MARK: Headline numbers

    private func kpis(_ stats: WebStats) -> some View {
        let s = stats.summary
        let span = max(1, (WebBean.day(stats.to).flatMap { to in
            WebBean.day(stats.from).flatMap { Calendar.current.dateComponents([.day], from: $0, to: to).day }
        } ?? 0) + 1)
        let perWeek = Double(s.shots) * 7 / Double(span)
        let coffee = stats.coffeeG >= 1000 ? (format(stats.coffeeG / 1000, digits: 2), "kg") : (format(stats.coffeeG, digits: 0), "g")
        let bags = stats.beans.filter { $0.beanId != nil }.count
        var tiles: [StatTile] = [
            StatTile(title: "Shots", value: "\(s.shots)", note: "\(format(perWeek, digits: 1)) a week · \(plural(stats.daysWithShots, "day", "days"))"),
            StatTile(title: "Rating", value: s.rating.map { format($0, digits: 1) } ?? "–", unit: s.rating == nil ? nil : "/5",
                     note: "\(plural(s.rated, "shot", "shots")) rated"),
            StatTile(title: "Ratio", value: s.ratio.map { "1:" + format($0, digits: 1) } ?? "–", note: "Mean, in to out"),
            StatTile(title: "Time", value: s.timeS.map { format($0, digits: 1) } ?? "–", unit: "s", note: "Mean shot time"),
        ]
        if stats.flow.curves > 0 {
            let drops = stats.flow.firstDropsS.map { "\(format($0, digits: 1)) s" } ?? "–"
            let stop = stats.flow.dropsToStopS.map { "\(format($0, digits: 1)) s" } ?? "–"
            tiles.append(StatTile(title: "Flow", value: stats.flow.meanFlow.map { format($0, digits: 1) } ?? "–", unit: "g/s",
                                  note: "First drops \(drops), then \(stop) to stop"))
        }
        tiles.append(StatTile(title: "Coffee", value: coffee.0, unit: coffee.1, note: "Ground, all doses"))
        tiles.append(StatTile(title: "Bags", value: "\(bags)", note: "With shots"))
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(tiles) { $0 }
        }
    }

    // MARK: Charts

    /// What a chart counts: shots or filter brews.
    private enum Count {
        case shots, brews
        var axis: String { self == .shots ? "Shots" : "Brews" }
        func label(_ n: Int) -> String { self == .shots ? plural(n, "shot", "shots") : plural(n, "brew", "brews") }
    }

    /// Shots or brews per week (or month), oldest first, the newest bar in
    /// the text colour.
    private func periodChart(monthly: Bool, _ periods: [(start: String, count: Int)], _ count: Count) -> some View {
        let points = periods.enumerated().compactMap { index, period in
            WebBean.day(period.start).map { (date: $0, shots: period.count, current: index == periods.count - 1) }
        }
        return Chart(points, id: \.date) { point in
            BarMark(x: .value(monthly ? "Month" : "Week", point.date, unit: monthly ? .month : .weekOfYear),
                    y: .value(count.axis, grown ? point.shots : 0))
                .foregroundStyle(point.current ? Palette.text : Palette.muted)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                .accessibilityLabel(monthly ? point.date.formatted(.dateTime.month(.wide).year())
                                            : "Week of \(point.date.formatted(.dateTime.day().month(.abbreviated)))")
                .accessibilityValue(count.label(point.shots))
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel(format: monthly ? .dateTime.month(.abbreviated) : .dateTime.day().month(.abbreviated))
                    .foregroundStyle(Palette.muted)
            }
        }
        .chartYAxis { countAxis }
        .frame(height: 170)
        .padding(.top, 6)
    }

    private func hourChart(_ hours: [Int], _ count: Count) -> some View {
        let peak = peakHour(hours)
        return Chart(Array(hours.enumerated()), id: \.offset) { hour, shots in
            hourBar(hour, shots: shots, axis: count.axis)
                .foregroundStyle(hour == peak && shots > 0 ? Palette.text : Palette.muted)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
                .accessibilityLabel(String(format: "%02d:00 to %02d:00", hour, (hour + 1) % 24))
                .accessibilityValue(count.label(shots))
        }
        .chartXScale(domain: -0.5...23.5)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18]) { value in
                AxisValueLabel {
                    if let hour = value.as(Int.self) { Text(String(format: "%02d", hour)).foregroundStyle(Palette.muted) }
                }
            }
        }
        .chartYAxis { countAxis }
        .frame(height: 150)
        .padding(.top, 6)
    }

    /// One hour's bar, 0.7 of the hour wide, as a rectangle with explicit edges: on
    /// a continuous axis an Int x with `width: .ratio` is binned and draws
    /// no bar.
    private func hourBar(_ hour: Int, shots: Int, axis: String) -> RectangleMark {
        let x = Double(hour)
        let start: PlottableValue<Double> = .value("Hour", x - 0.35)
        let end: PlottableValue<Double> = .value("Hour", x + 0.35)
        let base: PlottableValue<Int> = .value(axis, 0)
        let top: PlottableValue<Int> = .value(axis, grown ? shots : 0)
        return RectangleMark(xStart: start, xEnd: end, yStart: base, yEnd: top)
    }

    private var countAxis: some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
            AxisGridLine().foregroundStyle(Palette.divider)
            AxisValueLabel {
                if let n = value.as(Int.self) { Text("\(n)").foregroundStyle(Palette.muted) }
            }
        }
    }

    @ViewBuilder private func ratingByAge(_ stats: WebStats) -> some View {
        let rated = stats.daysOffRoast.filter { $0.summary.rating != nil }
        let best = rated.filter { $0.summary.rated >= 2 }.max { ($0.summary.rating ?? 0) < ($1.summary.rating ?? 0) }
        GroupBox {
            if rated.count >= 2 {
                Chart(rated, id: \.from) { age in
                    BarMark(x: .value("Days off roast", age.label), y: .value("Rating", grown ? age.summary.rating ?? 0 : 0))
                        .foregroundStyle(age.from == best?.from ? Palette.text : Palette.muted)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                        .accessibilityLabel("\(age.label) days off roast")
                        .accessibilityValue("\(format(age.summary.rating ?? 0, digits: 1)) over \(plural(age.summary.rated, "rated shot", "rated shots"))")
                }
                .chartYScale(domain: 0...5)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 1, 2, 3, 4, 5]) { value in
                        AxisGridLine().foregroundStyle(Palette.divider)
                        AxisValueLabel { if let n = value.as(Int.self) { Text("\(n)").foregroundStyle(Palette.muted) } }
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in AxisValueLabel().foregroundStyle(Palette.muted) }
                }
                .frame(height: 150)
                .padding(.top, 6)
            } else {
                Text("Rate shots from bags with a roast date, and this shows when the beans taste best.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
            }
        } label: {
            chartTitle("Rating by bean age",
                       sub: rated.count >= 2 ? (best.map { "best at \($0.label) days off roast" } ?? "days off roast") : nil)
        }
        .groupBoxStyle(PullCardStyle())
    }

    @ViewBuilder private func flowByAge(_ stats: WebStats) -> some View {
        let ages = stats.daysOffRoast.filter { $0.flow.curves > 0 }
        if ages.count >= 2 {
            GroupBox {
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("Days").gridColumnAlignment(.leading)
                        Text("First drops")
                        Text("To stop")
                        Text("Mean")
                        Text("Peak")
                    }
                    .font(.caption).foregroundStyle(Palette.muted)
                    ForEach(ages, id: \.from) { age in
                        Divider().overlay(Palette.divider)
                        GridRow {
                            Text(age.label).foregroundStyle(Palette.text)
                            Text(age.flow.firstDropsS.map { "\(format($0, digits: 1)) s" } ?? "–")
                            Text(age.flow.dropsToStopS.map { "\(format($0, digits: 1)) s" } ?? "–")
                            Text(age.flow.meanFlow.map { format($0, digits: 1) } ?? "–")
                            Text(age.flow.peakFlow.map { format($0, digits: 1) } ?? "–")
                        }
                        .font(.subheadline.monospacedDigit())
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 6)
                Text("Flow in g/s.").font(.caption).foregroundStyle(Palette.dim).padding(.top, 4)
            } label: {
                chartTitle("Flow by bean age", sub: "from \(plural(stats.flow.curves, "weight curve", "weight curves"))")
            }
            .groupBoxStyle(PullCardStyle())
        }
    }

    // MARK: Beans

    private func beans(_ stats: WebStats) -> some View {
        let most = max(stats.beans.first?.summary.shots ?? 1, 1)
        return GroupBox {
            PullRows {
                ForEach(Array(stats.beans.enumerated()), id: \.offset) { _, line in
                    let bean = line.beanId.flatMap { id in library.snapshot?.beans.first { $0.id == id } }
                    if let bean {
                        NavigationLink { WebBeanDetail(library: library, summary: bean) } label: {
                            beanRow(line, bean: bean, most: most, link: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        beanRow(line, bean: nil, most: most, link: false)
                    }
                }
            }
        } label: {
            chartTitle("Beans", sub: "Most shots first")
        }
        .groupBoxStyle(PullCardStyle())
    }

    private func beanRow(_ line: WebStats.BeanLine, bean: WebBean?, most: Int, link: Bool) -> some View {
        let s = line.summary
        let details = [bean?.roaster?.name, plural(s.shots, "shot", "shots"),
                       s.ratio.map { "1:" + format($0, digits: 1) }, s.timeS.map { "\(format($0, digits: 1)) s" }]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            WebBeanArtwork(library: library, beanID: line.beanId, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(line.name).lineLimit(1)
                Text(details).font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted).lineLimit(1)
                // Its share of the shots, against the bag with the most.
                GeometryReader { geo in
                    Capsule().fill(Palette.divider)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Palette.muted)
                                .frame(width: geo.size.width * (grown ? Double(s.shots) / Double(most) : 0))
                        }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            if let rating = s.rating {
                HStack(spacing: 4) {
                    Image("PullTabMark").resizable().frame(width: 12, height: 12).foregroundStyle(Palette.crema)
                    Text(format(rating, digits: 1)).font(.subheadline.monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rated \(format(rating, digits: 1)) of 5")
            }
            if link {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Palette.dim)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Brews

    /// Filter brews (`stats.filter`): the headline numbers, brews per week
    /// or month, when you brew and the beans, then brewers, methods and
    /// recipes, most brews first. The newer sections show only when the
    /// server sends them and they have a brew.
    @ViewBuilder private func brewSection(_ filter: WebStats.Filter) -> some View {
        let s = filter.summary
        let water: (String, String)? = s.waterG.map { $0 >= 1000 ? (format($0 / 1000, digits: 1), "L") : (format($0, digits: 0), "g") }
        let tiles: [StatTile] = [
            StatTile(title: "Brews", value: "\(s.brews)", note: "Every method"),
            StatTile(title: "Rating", value: s.rating.map { format($0, digits: 1) } ?? "–", unit: s.rating == nil ? nil : "/5",
                     note: "\(plural(s.rated, "brew", "brews")) rated"),
            StatTile(title: "Ratio", value: s.ratio.map { "1:" + format($0, digits: 1) } ?? "–", note: "Mean, coffee to water"),
            StatTile(title: "Time", value: s.durationDs.map { brewClock(Int($0.rounded())) } ?? "–", note: "Mean brew time"),
            StatTile(title: "Coffee", value: s.coffeeG.map { format($0, digits: 0) } ?? "–", unit: "g", note: "Ground for brews"),
            StatTile(title: "Water", value: water?.0 ?? "–", unit: water?.1, note: "Poured"),
        ]
        VStack(alignment: .leading, spacing: 10) {
            kindHeader(brew: true).padding(.top, 8)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(tiles) { $0 }
            }
        }
        let periods = filter.periods ?? []
        if periods.contains(where: { $0.brews > 0 }) {
            GroupBox { periodChart(monthly: filter.period == "month", periods.map { ($0.start, $0.brews) }, .brews) } label: {
                Text(filter.period == "month" ? "Brews per month" : "Brews per week")
            }
            .groupBoxStyle(PullCardStyle())
        }
        if let hours = filter.hours, hours.contains(where: { $0 > 0 }) {
            GroupBox { hourChart(hours, .brews) } label: {
                chartTitle("When you brew", sub: "most around \(String(format: "%02d", peakHour(hours))):00")
            }
            .groupBoxStyle(PullCardStyle())
        }
        brewBeans(filter.beans ?? [])
        brewLines("Brewers", filter.brewers)
        brewLines("Methods", filter.methods.map { line in
            WebStats.Filter.Line(id: line.id, name: BrewMethod.label(line.id) ?? line.name, summary: line.summary)
        })
        brewLines("Recipes", filter.recipes)
    }

    /// "Espresso" over the shot numbers (shown only when filter brews follow),
    /// "Filter" over the brew numbers, as the list filters say.
    private func kindHeader(brew: Bool) -> some View {
        HStack(spacing: 6) {
            if brew {
                BrewGlyph(outline: Palette.text, drop: Palette.straw, height: 17)
            } else {
                Image("PullTabMark").resizable().frame(width: 17, height: 17).foregroundStyle(Palette.text)
                    .accessibilityHidden(true)
            }
            Text(brew ? "Filter" : "Espresso").font(.title3.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func brewLines(_ title: String, _ lines: [WebStats.Filter.Line]) -> some View {
        if !lines.isEmpty {
            let most = max(lines.first?.summary.brews ?? 1, 1)
            GroupBox {
                PullRows {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        brewRow(line, most: most)
                    }
                }
            } label: {
                chartTitle(title, sub: "Most brews first")
            }
            .groupBoxStyle(PullCardStyle())
        }
    }

    /// The bags brewed most, each opening its bean page when it's in the
    /// library, as the espresso Beans list.
    @ViewBuilder private func brewBeans(_ lines: [WebStats.Filter.BeanLine]) -> some View {
        if !lines.isEmpty {
            let most = max(lines.first?.summary.brews ?? 1, 1)
            GroupBox {
                PullRows {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        let row = WebStats.Filter.Line(id: line.id, name: line.name, summary: line.summary)
                        if let bean = library.snapshot?.beans.first(where: { $0.id == line.id }) {
                            NavigationLink { WebBeanDetail(library: library, summary: bean) } label: {
                                brewRow(row, most: most, artwork: line.id, link: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            brewRow(row, most: most, artwork: line.id)
                        }
                    }
                }
            } label: {
                chartTitle("Beans", sub: "Most brews first")
            }
            .groupBoxStyle(PullCardStyle())
        }
    }

    /// One line of a brew list; `artwork` (a bean id) puts the bag's art in
    /// front, `link` a chevron after.
    private func brewRow(_ line: WebStats.Filter.Line, most: Int, artwork: String? = nil, link: Bool = false) -> some View {
        let s = line.summary
        let details = [plural(s.brews, "brew", "brews"), s.ratio.map { "1:" + format($0, digits: 1) },
                       s.durationDs.map { brewClock(Int($0.rounded())) }]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            if let artwork { WebBeanArtwork(library: library, beanID: artwork, size: 40) }
            VStack(alignment: .leading, spacing: 4) {
                Text(line.name).lineLimit(1)
                Text(details).font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted).lineLimit(1)
                GeometryReader { geo in
                    Capsule().fill(Palette.divider)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Palette.muted)
                                .frame(width: geo.size.width * (grown ? Double(s.brews) / Double(most) : 0))
                        }
                }
                .frame(height: 3)
                .accessibilityHidden(true)
            }
            Spacer(minLength: 4)
            if let rating = s.rating {
                HStack(spacing: 4) {
                    BrewGlyph(outline: Palette.muted, drop: Palette.straw, height: 12, weight: 5)
                    Text(format(rating, digits: 1)).font(.subheadline.monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rated \(format(rating, digits: 1)) of 5")
            }
            if link {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Palette.dim)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Helpers

    private func peakHour(_ hours: [Int]) -> Int {
        hours.enumerated().max { $0.element < $1.element }?.offset ?? 0
    }
}

/// A headline number: a small label, the value large with its unit, and a
/// muted line under it. The digits roll when the range changes.
private struct StatTile: View, Identifiable {
    let title: String
    let value: String
    var unit: String? = nil
    let note: String
    var id: String { title }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 28).monospacedDigit())
                    .tracking(-0.5)
                    .contentTransition(.numericText())
                if let unit { Text(unit).font(.system(size: 14)).foregroundStyle(Palette.muted) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(note).font(.caption).foregroundStyle(Palette.muted).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(Palette.card, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.cardBorder) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value + (unit.map { " \($0)" } ?? ""), note].joined(separator: ", "))
    }
}

private func format(_ value: Double, digits: Int) -> String {
    value.formatted(.number.precision(.fractionLength(digits)))
}

private func plural(_ n: Int, _ one: String, _ many: String) -> String {
    "\(n) \(n == 1 ? one : many)"
}
#endif
