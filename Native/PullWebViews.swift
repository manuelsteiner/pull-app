#if os(iOS)
import Charts
import SwiftUI

private extension View {
    @ViewBuilder func libraryToolbarTitle(_ title: LocalizedStringKey) -> some View {
        if #available(iOS 27.2, *) {
            navigationTitle(Text(title))
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbarTitleAlignment(.leading)
        } else {
            toolbarTitleDisplayMode(.inline)
                .toolbar {
                    if #available(iOS 26, *) {
                        ToolbarItem(placement: .topBarLeading) {
                            libraryToolbarHeading(title)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) {
                            libraryToolbarHeading(title)
                        }
                    }
                }
        }
    }

    private func libraryToolbarHeading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title2.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct WebBeanArtwork: View {
    let library: PullWebLibrary
    let beanID: String?
    let size: CGFloat
    @State private var displayed: (key: ArtworkKey, image: UIImage)?

    private struct ArtworkKey: Equatable {
        let session: UUID
        let beanID: String?
        let activePath: String?
    }

    var body: some View {
        let active = library.snapshot?.beans.first { $0.id == beanID }
        let key = ArtworkKey(session: library.sessionID, beanID: beanID, activePath: active?.artwork?.url)
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Palette.text.opacity(0.055))
            if let displayed, displayed.key == key {
                Image(uiImage: displayed.image)
                    .resizable().scaledToFit().padding(4)
                    .accessibilityIdentifier("web-bag-image")
            } else {
                Image("BeanBag").resizable().scaledToFit()
                    .frame(width: size * 0.43, height: size * 0.43)
                    .foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("web-bag-placeholder")
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: key) {
            guard let beanID, let origin = library.credential?.origin,
                  let bean = try? await library.historicalBean(beanID),
                  let artwork = bean.artwork,
                  !Task.isCancelled, library.sessionID == key.session,
                  let image = try? await PullWebAPI.thumbnail(origin: origin, path: artwork.url, cutout: bean.cutout != nil),
                  !Task.isCancelled, library.sessionID == key.session else { return }
            displayed = (key, image)
        }
    }
}

struct WebPullView: View {
    let library: PullWebLibrary
    let ownedObserver: ShotStopperObserver
    var visible = true

    var body: some View {
        OwnedPullControls(observer: ownedObserver, credential: library.credential,
                          beans: library.pullBeans, visible: visible)
    }
}

struct WebHubNextBean: View {
    let library: PullWebLibrary
    let hubID: String
    @Environment(ShotStopperObserver.self) private var observer
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var choosingBean = false

    var body: some View {
        Section("Next bean") {
            if let hub = library.hubs?.first(where: { $0.id == hubID }), let snapshot = library.snapshot {
                currentPick(hub, beans: snapshot.beans)
            } else if let problem = library.hubError ?? library.error {
                Text(problem).font(.footnote).foregroundStyle(Palette.muted)
            } else {
                ProgressView()
            }
        }
        .onChange(of: observer.controlExecution) { _, running in
            if running { choosingBean = false }
        }
        .task(id: hubID) {
            library.selectHub(hubID)
            if library.snapshot == nil { await library.refresh() }
            else { await library.refreshHubs() }
            if !Task.isCancelled { library.selectHub(hubID) }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                await library.refreshHubs()
            }
        }
    }

    private func currentPick(_ hub: WebHub, beans: [WebBean]) -> some View {
        let bean = beans.first { $0.id == hub.pick?.beanId }
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                choosingBean = true
            } label: {
                HStack(spacing: 12) {
                    WebBeanArtwork(library: library, beanID: bean?.id, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bean?.name ?? (hub.pick == nil ? "Choose a bean" : "Bean unavailable"))
                            .font(.title2.weight(.medium))
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(Palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .keyboardShortcut(sizeClass == .regular ? KeyboardShortcut("b", modifiers: .command) : nil)
            .accessibilityIdentifier("web-next-bean")
            .disabled(beans.isEmpty || library.hubError != nil || library.pendingBeanID != nil || observer.controlExecution)
            .popover(isPresented: $choosingBean, arrowEdge: .top) {
                WebBeanPicker(library: library, hubID: hub.id, hubName: hub.name,
                              session: library.sessionID)
                    .frame(width: sizeClass == .regular ? 320 : nil,
                           height: sizeClass == .regular ? 480 : nil)
                    .presentationCompactAdaptation(.sheet)
                    .presentationBackground(Palette.background)
            }

            if let target = hub.pick?.targetG {
                Text("\(target) g target").foregroundStyle(Palette.muted)
            }
            if let bean {
                let dose = bean.doseDg.map { "\(tenths($0)) g in" }
                let grind = bean.lastGrind.flatMap { $0.isEmpty ? nil : "grind \($0)" }
                let setup = [dose, grind].compactMap { $0 }.joined(separator: " · ")
                if !setup.isEmpty { Text(setup).font(.footnote).foregroundStyle(Palette.muted) }
            }
            if let pick = hub.pick {
                Label(pick.seenAt == nil ? "Waiting for hub to fetch pick" : "Pick fetched by hub",
                      systemImage: pick.seenAt == nil ? "clock" : "checkmark")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            if !choosingBean, let error = library.pickError {
                Text(error).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }
}

struct WebBeansView: View {
    let library: PullWebLibrary

    @State private var adding = false
    @State private var archived: [WebBean]?
    @State private var archiveError: String?
    @State private var archiveAttempt = 0

    var body: some View {
        NavigationStack {
            list
                .sheet(isPresented: $adding) { WebBeanEditor(library: library, bean: nil) { _ in } }
        }
        .id(library.sessionID)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WebLibraryStatus(library: library)
                if let beans = library.snapshot?.beans { beanList(beans) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background)
        .refreshable { await library.refresh() }
        .libraryToolbarTitle("Beans")
        .toolbar {
            if library.credential != nil, library.snapshot != nil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        archiveList
                    } label: {
                        Label("Archived beans", systemImage: "archivebox")
                            .labelStyle(.iconOnly)
                    }
                    .help("Archived beans")
                    Button("Add bean", systemImage: "plus") { adding = true }
                        .labelStyle(.iconOnly)
                        .help("Add bean")
                }
            }
        }

    }

    private var archiveList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let archiveError {
                    Text(archiveError).foregroundStyle(Palette.muted)
                    Button("Retry") { archiveAttempt += 1 }
                } else if let archived {
                    beanList(archived, empty: "No archived beans.")
                } else {
                    ProgressView("Loading archived beans…")
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background)
        .navigationTitle("Archived beans")
        .task(id: library.beanArchiveRevision) { await loadArchive() }
        .task(id: archiveAttempt) { if archiveAttempt > 0 { await loadArchive() } }
        .refreshable { await loadArchive() }
    }

    private func loadArchive() async {
        let session = library.sessionID
        archiveError = nil
        do {
            let beans = try await library.readArchivedBeans(session: session)
            if !Task.isCancelled { archived = beans }
        } catch {
            if !Task.isCancelled, session == library.sessionID { archiveError = PullWebError.message(error) }
        }
    }

    private func beanList(_ beans: [WebBean], empty: String = "No active beans.") -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if beans.isEmpty {
                Label(empty, image: "BeanBag")
                    .foregroundStyle(Palette.muted).padding(.vertical, 8)
            }
            ForEach(beans) { bean in
                NavigationLink {
                    WebBeanDetail(library: library, summary: bean)
                } label: {
                    beanRow(bean)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                Divider().padding(.leading, 64)
            }
        }
    }

    private func beanRow(_ bean: WebBean) -> some View {
        HStack(spacing: 12) {
            WebBeanArtwork(library: library, beanID: bean.id, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(bean.name).font(.body.weight(.medium))
                if !bean.subtitle.isEmpty {
                    Text(bean.subtitle).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 4)
            if let target = bean.targetG {
                Text("\(target) g").font(.subheadline.monospacedDigit()).foregroundStyle(Palette.muted)
            }
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Palette.muted).accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("web-home-bean-\(bean.id)")
    }
}

private struct WebBeanPicker: View {
    let library: PullWebLibrary
    let hubID: String
    let hubName: String
    let session: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let beans = library.snapshot?.beans ?? []
        let new = beans.filter { $0.lastPulledAt == nil }.sorted { ($0.createdAt ?? 0) > ($1.createdAt ?? 0) }
        let pulled = beans.filter { $0.lastPulledAt != nil }.sorted { ($0.lastPulledAt ?? 0) > ($1.lastPulledAt ?? 0) }
        let pick = library.hubs?.first { $0.id == hubID }?.pick
        NavigationStack {
            List {
                Text(hubName).foregroundStyle(Palette.muted)
                if let error = library.pickError ?? library.hubError {
                    Text(error).foregroundStyle(Palette.muted)
                }
                if library.hubError != nil {
                    Button("Refresh hubs") { Task { await library.refreshHubs() } }
                }
                if !new.isEmpty { section("New bags", beans: new, selected: pick?.beanId) }
                if !pulled.isEmpty { section("Pulled", beans: pulled, selected: pick?.beanId) }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background)
            .navigationTitle("Next bean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .disabled(library.pendingBeanID != nil)
                }
            }
        }
        .interactiveDismissDisabled(library.pendingBeanID != nil)
    }

    private func section(_ title: String, beans: [WebBean], selected: String?) -> some View {
        Section(title) {
            ForEach(beans) { bean in
                Button {
                    Task {
                        if await library.setPick(hubID: hubID, beanID: bean.id, session: session) {
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        WebBeanArtwork(library: library, beanID: bean.id, size: 46)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bean.name).font(.body.weight(.medium))
                            if !bean.subtitle.isEmpty {
                                Text(bean.subtitle).font(.subheadline).foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer()
                        if let target = bean.targetG { Text("\(target) g").foregroundStyle(Palette.muted) }
                        if library.pendingBeanID == bean.id {
                            ProgressView().accessibilityLabel("Saving pick")
                        } else if selected == bean.id {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("web-bean-\(bean.id)")
                .accessibilityAddTraits(selected == bean.id ? .isSelected : [])
                .disabled(library.pendingBeanID != nil || library.hubError != nil || selected == bean.id)
            }
        }
    }
}

struct WebShotList: View {
    let library: PullWebLibrary
    var selectedID: String? = nil
    var select: ((WebShot) -> Void)? = nil
    @State private var adding = false
    @State private var now = Date.now

    private var calendar: Calendar { library.shotCalendar }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                WebLibraryStatus(library: library)
                WebShotUndo(library: library)
                if let snapshot = library.snapshot {
                    if snapshot.shots.isEmpty {
                        Label("No shots yet.", systemImage: "drop")
                            .foregroundStyle(Palette.muted).padding(.vertical, 8)
                    }
                    ForEach(ShotDay.group(snapshot.shots, calendar: calendar, date: \.date)) { day in
                        Section {
                            ForEach(day.shots) { shot in
                                shotLink(shot)
                            }
                        } header: {
                            Text(day.title(calendar: calendar, now: now))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.muted)
                                .padding(.top, 8)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background)
        .refreshable { await library.refresh() }
        .libraryToolbarTitle("Shots")
        .toolbar {
            if library.credential != nil, library.snapshot != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Log shot", systemImage: "plus") { adding = true }
                        .labelStyle(.iconOnly)
                        .help("Log shot")
                }
            }
        }

        .task(id: calendar.timeZone) {
            while !Task.isCancelled {
                now = .now
                guard let midnight = calendar.dateInterval(of: .day, for: now)?.end else { return }
                do { try await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSinceNow + 0.25))) }
                catch { return }
            }
        }
        .sheet(isPresented: $adding) {
            WebShotEditor(library: library, shot: nil, session: library.sessionID) { shot in
                select?(shot)
            }
        }
    }

    @ViewBuilder private func shotLink(_ shot: WebShot) -> some View {
        if let select {
            Button { select(shot) } label: { row(shot) }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityAddTraits(shot.id == selectedID ? .isSelected : [])
                .accessibilityIdentifier("web-shot-\(shot.id)")
        } else {
            NavigationLink {
                WebShotDetail(library: library, summary: shot)
            } label: { row(shot) }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityIdentifier("web-shot-\(shot.id)")
        }
    }

    private func row(_ shot: WebShot) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                WebBeanArtwork(library: library, beanID: shot.bean?.id, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(shot.name).font(.body.weight(.medium))
                    Text(library.shotDate(shot.date, includeDay: false))
                        .font(.footnote).foregroundStyle(Palette.muted)
                        .accessibilityLabel(library.shotDate(shot.date))
                    let duration = shot.durationDs.map { "\(tenths($0)) s" }
                    let yield = shot.yieldDg.map { "\(tenths($0)) g" }
                    let rating = shot.rating.map { "Rating \($0)/5" }
                    let details = [duration, yield, rating].compactMap { $0 }.joined(separator: " · ")
                    if !details.isEmpty {
                        Text(details).font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            Divider().padding(.leading, 64)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shot.id == selectedID ? Palette.line.opacity(0.35) : .clear)
        .contentShape(Rectangle())
    }
}

struct WebShotUndo: View {
    let library: PullWebLibrary
    var beanID: String? = nil

    var body: some View {
        if let shot = library.recentlyDeletedShot, beanID == nil || shot.bean?.id == beanID {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Deleted shot: \(shot.name)").foregroundStyle(Palette.muted)
                    Spacer(minLength: 8)
                    if library.changingShot { ProgressView("Restoring…") }
                    else {
                        Button("Undo", systemImage: "arrow.uturn.backward") {
                            Task { await library.restoreLastDeletedShot() }
                        }
                        .pullGlassButton(fallback: PullSecondaryActionStyle())
                    }
                }
                if let error = library.restoreError { Text(error).font(.footnote).foregroundStyle(Palette.muted) }
            }
            .font(.subheadline)
        }
    }
}

private struct WebLibraryStatus: View {
    let library: PullWebLibrary

    var body: some View {
        if let error = library.error {
            VStack(alignment: .leading, spacing: 8) {
                Text(error).foregroundStyle(Palette.muted)
                if library.snapshot != nil { Text("Showing the last loaded data.").font(.caption) }
                if library.credential != nil {
                    Button("Retry") { Task { await library.refresh() } }
                }
            }
        }
        if library.isLoading && library.snapshot == nil {
            ProgressView("Loading from pull-web…")
        }
    }
}

struct WebShotDetail: View {
    let library: PullWebLibrary
    let summary: WebShot
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var deleting = false
    @State private var confirmingDelete = false
    @State private var deleteError: String?
    @State private var shot: WebShot?
    @State private var curve: WebCurve?
    @State private var error: String?
    @State private var loading = true
    @State private var attempt = 0
    @State private var editing: EditPresentation?

    private struct EditPresentation: Identifiable {
        let id = UUID()
        let shot: WebShot
        let session: UUID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if library.credential != nil {
                    let detail = shot ?? summary
                    HStack(alignment: .top, spacing: 14) {
                        WebBeanArtwork(library: library, beanID: detail.bean?.id, size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.name).font(.title2.weight(.medium))
                            if let roaster = detail.bean?.roaster, !roaster.isEmpty {
                                Text(roaster).font(.subheadline).foregroundStyle(Palette.muted)
                            }
                            Text(library.shotDate(detail.date))
                                .font(.footnote).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 4)
                    }
                    if let deleteError { Text(deleteError).foregroundStyle(Palette.muted) }
                    if deleting {
                        ProgressView("Deleting shot…")
                    }
                    if let duration = detail.durationDs { LabeledContent("Duration", value: "\(tenths(duration)) s") }
                    if let yield = detail.yieldDg { LabeledContent("Yield", value: "\(tenths(yield)) g") }
                    Divider()
                    thisShotChart(title: "Shot curve")
                    Divider()
                    metrics(detail)
                } else {
                    Text("Pair again to view shots.").foregroundStyle(Palette.muted)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background)
        .navigationTitle("Shot")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let shot, library.credential != nil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        WebComparePage(library: library, original: shot)
                    } label: {
                        Label("Compare", systemImage: "chart.xyaxis.line")
                            .labelStyle(.iconOnly)
                    }
                    .help("Compare shots")
                    .accessibilityIdentifier("shot-compare")
                    .disabled(library.changingShot)
                    editAction(shot)
                    Menu {
                        Button("Delete shot", role: .destructive) { confirmingDelete = true }
                    } label: {
                        Label("Shot actions", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(library.changingShot)
                }
            }
        }

        .sheet(item: $editing) { edit in
            WebShotEditor(library: library, shot: edit.shot, session: edit.session) { shot = $0 }
        }
        .confirmationDialog("Delete this shot?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete shot", role: .destructive) { delete() }
        } message: {
            Text("The shot is removed from history. You can undo your latest deletion in this session.")
        }
        .task(id: LoadID(session: library.sessionID, shot: summary.id, attempt: attempt)) { await load() }
    }

    private func thisShotChart(title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if loading {
                ProgressView("Loading shot detail…")
            } else if let error {
                Text(error).foregroundStyle(Palette.muted)
                Button("Retry") { attempt += 1 }
            } else if let curve {
                curveSection(curve)
            } else {
                Text("No curve for this shot.").foregroundStyle(Palette.muted)
            }
        }
    }

    private func editAction(_ shot: WebShot) -> some View {
        Button("Edit", systemImage: "pencil") {
            editing = EditPresentation(shot: shot, session: library.sessionID)
        }
        .labelStyle(.iconOnly)
        .help("Edit shot")
        .keyboardShortcut(sizeClass == .regular ? KeyboardShortcut("e", modifiers: .command) : nil)
        .disabled(library.changingShot)
    }

    private func delete() {
        guard let shot, !library.changingShot else { return }
        let session = library.sessionID
        deleting = true
        deleteError = nil
        Task {
            defer { deleting = false }
            do {
                try await library.deleteShot(shot, session: session)
                if !embedded { dismiss() }
            } catch {
                if session == library.sessionID { deleteError = PullWebError.message(error) }
            }
        }
    }

    private func metrics(_ shot: WebShot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if shot.targetG != nil || shot.doseDg != nil || shot.ratio != nil || shot.grinder?.name != nil ||
                shot.grind?.isEmpty == false || shot.prep?.isEmpty == false || shot.preBrew != nil ||
                shot.boiler?.current != nil || shot.boiler?.target != nil || shot.source != nil || shot.ended != nil {
                GroupBox("Recipe") {
                    VStack(spacing: 8) {
                        if let target = shot.targetG { LabeledContent("Target", value: "\(target) g") }
                        if let dose = shot.doseDg { LabeledContent("Dose", value: "\(tenths(dose)) g") }
                        if let ratio = shot.ratio { LabeledContent("Ratio", value: "1 : " + ratio.formatted(.number.precision(.fractionLength(0...2)))) }
                        if let grinder = shot.grinder?.name { LabeledContent("Grinder", value: grinder) }
                        if let grind = shot.grind, !grind.isEmpty { LabeledContent("Grind", value: grind) }
                        if let prep = shot.prep, !prep.isEmpty {
                            LabeledContent("Prep", value: prep.map { [$0.name ?? "Unknown tool", $0.setting].filter { !$0.isEmpty }.joined(separator: " ") }.joined(separator: " → "))
                        }
                        if let pre = shot.preBrew { LabeledContent("Pre-brew", value: "\(shotTime(pre.in)) + \(shotTime(pre.out)) s") }
                        if let current = shot.boiler?.current { LabeledContent("Boiler", value: "\(shotTime(current)) °C") }
                        if let target = shot.boiler?.target { LabeledContent("Boiler target", value: "\(shotTime(target)) °C") }
                        if let source = shot.source { LabeledContent("Source", value: source.capitalized) }
                        if let ended = shot.ended { LabeledContent("Stopped", value: ended.capitalized) }
                    }
                }
            }
            if shot.rating != nil || shot.note?.isEmpty == false {
                GroupBox("Tasting") {
                    VStack(alignment: .leading, spacing: 8) {
                        if let rating = shot.rating { LabeledContent("Rating", value: "\(rating)/5") }
                        if let note = shot.note, !note.isEmpty { Text(note) }
                    }
                }
            }
        }
        .monospacedDigit()
    }

    @ViewBuilder
    private func curveSection(_ curve: WebCurve) -> some View {
        let weight = curve.points
        let flow = curve.flowPoints
        let hasWeight = (weight.first?.seconds ?? 0) < (weight.last?.seconds ?? 0)
        let hasFlow = (flow.first?.seconds ?? 0) < (flow.last?.seconds ?? 0)

        if hasWeight || hasFlow {
            WebShotCurveChart(weight: hasWeight ? weight : [], flow: hasFlow ? flow : [],
                              firstDrops: curve.firstDropsSeconds,
                              stop: shot?.durationDs.flatMap { $0 > 0 ? Double($0) / 10 : nil },
                              goal: hasWeight ? curve.goalSeconds(shot?.targetG) : nil,
                              goalLabel: shot?.targetG.map { "Goal \($0) g" } ?? "Goal")
            if !hasFlow { Text("Flow curve unavailable.").font(.footnote).foregroundStyle(Palette.muted) }
        } else {
            Text("Too few samples to draw a curve.").foregroundStyle(Palette.muted)
        }

        if let firstDrops = curve.firstDropsDs {
            LabeledContent("First drops", value: "\(tenths(firstDrops)) s")
        }
        flowMetric("Mean flow", curve.meanFlow)
        flowMetric("Peak flow", curve.peakFlow)
        flowMetric("Flow at the end", curve.endFlow)

        let received = curve.samplesReceived ?? weight.count
        if let total = curve.samplesTotal, total >= received {
            Text(total > received ? "\(received) of \(total) samples · Partial capture" : "\(received) of \(total) samples")
                .font(.footnote).foregroundStyle(Palette.muted)
        } else {
            Text("\(received) samples").font(.footnote).foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder
    private func flowMetric(_ title: String, _ reading: Double?) -> some View {
        if let reading { LabeledContent(title, value: "\(reading.formatted(.number.precision(.fractionLength(1)))) g/s") }
    }

    private struct LoadID: Hashable {
        let session: UUID
        let shot: String
        let attempt: Int
    }

    private func load() async {
        guard let credential = library.credential else { return }
        let session = library.sessionID
        loading = true
        shot = nil
        curve = nil
        error = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            let detail = try await PullWebAPI.shot(credential, id: summary.id)
            guard !Task.isCancelled, library.sessionID == session else { return }
            shot = detail
            let result = try await PullWebAPI.curve(credential, id: summary.id)
            if !Task.isCancelled, library.sessionID == session { curve = result }
        } catch {
            guard !Task.isCancelled, library.sessionID == session else { return }
            if !library.handleRevocation(error, credential: credential) {
                self.error = PullWebError.message(error)
            }
        }
    }
}

private struct WebShotCurveChart: View {
    let weight: [ShotSample]
    let flow: [WebCurve.FlowPoint]
    let firstDrops: Double?
    let stop: Double?
    let goal: Double?
    let goalLabel: String
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selectedTime: Double?
    @State private var hoverTime: Double?

    var body: some View {
        let times = Set(weight.map(\.seconds) + flow.map(\.seconds)).sorted()
        let bottom = min(0, weight.map(\.grams).min() ?? 0)
        let top = max(1, weight.map(\.grams).max() ?? 0)
        let lowFlow = min(0, flow.map(\.gramsPerSecond).min() ?? 0)
        let highFlow = max(0, flow.map(\.gramsPerSecond).max() ?? 0)
        let flowStep = max(0.25, ((highFlow - lowFlow) / 2).rounded(.up) / 2)
        let flowBottom = (lowFlow / flowStep).rounded(.down) * flowStep
        let flowTop = max(flowStep, (highFlow / flowStep).rounded(.up) * flowStep)
        let flowTicks = Array(stride(from: flowBottom, through: flowTop, by: flowStep))
        let timeEnd = times.last ?? 1
        // Only the plotted position is converted to the weight axis. Flow
        // labels and the inspection readout retain the original units.
        let plotFlow: (Double) -> Double = { bottom + (($0 - flowBottom) / (flowTop - flowBottom)) * (top - bottom) }
        let inspectionTime = hoverTime ?? selectedTime
        let selectedWeight = weight.last { $0.seconds == inspectionTime }?.grams
        let selectedFlow = flow.last { $0.seconds == inspectionTime }?.gramsPerSecond
        let readout = inspectionTime.map { description(at: $0, weight: selectedWeight, flow: selectedFlow) }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if !weight.isEmpty { Text("Weight (g)").foregroundStyle(Palette.text) }
                Spacer()
                if !flow.isEmpty { Text("Flow (g/s)").foregroundStyle(Palette.muted) }
            }
            .font(.caption)

            Chart {
                ForEach(Array(chartSegments(weight, time: \.seconds).enumerated()), id: \.offset) { index, segment in
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Time (s)", point.seconds),
                                 y: .value("Weight (g)", point.grams), series: .value("Series", "Weight \(index)"))
                            .interpolationMethod(.catmullRom)
                            .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(Palette.text)
                            .accessibilityLabel("Weight at \(point.seconds.formatted()) seconds")
                            .accessibilityValue("\(point.grams.formatted()) grams")
                    }
                }
                ForEach(Array(chartSegments(flow, time: \.seconds).enumerated()), id: \.offset) { index, segment in
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Time (s)", point.seconds),
                                 y: .value("Flow plot position", plotFlow(point.gramsPerSecond)),
                                 series: .value("Series", "Flow \(index)"))
                            .lineStyle(.init(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [4, 3]))
                            .foregroundStyle(Palette.muted)
                            .accessibilityLabel("Flow at \(point.seconds.formatted()) seconds")
                            .accessibilityValue("\(point.gramsPerSecond.formatted()) grams per second")
                    }
                }
                if let firstDrops, (0...timeEnd).contains(firstDrops) {
                    RuleMark(x: .value("First drops", firstDrops))
                        .lineStyle(.init(lineWidth: 1, dash: [2, 3]))
                        .foregroundStyle(Palette.muted)
                        .accessibilityHidden(true)
                }
                if let stop, (0...timeEnd).contains(stop) {
                    RuleMark(x: .value("Stop", stop))
                        .lineStyle(.init(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Palette.muted)
                        .annotation(position: .top, alignment: .trailing, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            Text("Stop").font(.caption2).foregroundStyle(Palette.muted)
                        }
                }
                if let goal, (0...timeEnd).contains(goal) {
                    RuleMark(x: .value(goalLabel, goal))
                        .lineStyle(.init(lineWidth: 1.5, dash: [1, 3]))
                        .foregroundStyle(Palette.text)
                        .annotation(position: .bottom, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            Text(goalLabel).font(.caption2)
                        }
                }
                if let inspectionTime {
                    RuleMark(x: .value("Selected time", inspectionTime))
                        .foregroundStyle(Palette.muted)
                        .accessibilityHidden(true)
                    if let selectedWeight {
                        PointMark(x: .value("Selected time", inspectionTime), y: .value("Weight", selectedWeight))
                            .foregroundStyle(Palette.text)
                            .accessibilityHidden(true)
                    }
                    if let selectedFlow {
                        PointMark(x: .value("Selected time", inspectionTime), y: .value("Flow plot position", plotFlow(selectedFlow)))
                            .foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                    }
                }
            }
            .chartXScale(domain: 0...timeEnd)
            .chartYScale(domain: bottom...top)
            .chartXAxisLabel("Time (s)")
            .chartYAxis {
                if !weight.isEmpty {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) {
                        AxisGridLine().foregroundStyle(Palette.line)
                        AxisValueLabel().foregroundStyle(Palette.muted)
                    }
                }
                if !flow.isEmpty {
                    AxisMarks(position: .trailing, values: flowTicks.map(plotFlow)) { tick in
                        AxisValueLabel {
                            Text(flowTicks[tick.index].formatted(.number.precision(.fractionLength(0...2))))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { tap in
                            inspect(tap.location, from: tap.location, proxy: proxy, geometry: geometry, times: times)
                        })
                        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
                            guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                            inspect(drag.location, from: drag.startLocation, proxy: proxy, geometry: geometry, times: times)
                        })
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location): hoverTime = sample(at: location, proxy: proxy, geometry: geometry, times: times)
                            case .ended: hoverTime = nil
                            }
                        }
                        .accessibilityHidden(true)
                }
            }
            .frame(height: sizeClass == .regular ? 260 : 210)
            .accessibilityLabel(flow.isEmpty ? "Shot weight curve" : weight.isEmpty ? "Shot flow curve" : "Shot weight and flow curves")
            .accessibilityIdentifier("web-shot-curve")

            Text(readout ?? "Tap or drag across the chart to inspect")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .accessibilityLabel("Inspect shot curve")
                .accessibilityValue(readout ?? "No sample selected")
                .accessibilityIdentifier("web-curve-inspection")
                .accessibilityAdjustableAction { direction in
                    let index = selectedTime.flatMap { times.firstIndex(of: $0) }
                    switch direction {
                    case .increment:
                        selectedTime = times[min((index ?? -1) + 1, times.count - 1)]
                    case .decrement:
                        selectedTime = times[max((index ?? times.count) - 1, 0)]
                    @unknown default:
                        break
                    }
                }
        }
    }

    private func inspect(_ location: CGPoint, from start: CGPoint, proxy: ChartProxy,
                         geometry: GeometryProxy, times: [Double]) {
        guard let frame = proxy.plotFrame else { return }
        let plot = geometry[frame]
        guard plot.contains(start) else { return }
        selectedTime = sample(at: location, proxy: proxy, geometry: geometry, times: times, clamp: true)
    }

    private func sample(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy,
                        times: [Double], clamp: Bool = false) -> Double? {
        guard let frame = proxy.plotFrame else { return nil }
        let plot = geometry[frame]
        guard clamp || plot.contains(location) else { return nil }
        let x = min(max(location.x - plot.minX, 0), plot.width)
        guard let time: Double = proxy.value(atX: x) else { return nil }
        return times.min { abs($0 - time) < abs($1 - time) }
    }

    private func description(at time: Double, weight grams: Double?, flow rate: Double?) -> String {
        var parts = ["\(time.formatted(.number.precision(.fractionLength(1)))) s"]
        if !weight.isEmpty {
            parts.append(grams.map { "\($0.formatted(.number.precision(.fractionLength(1)))) g" } ?? "No weight sample")
        }
        if !flow.isEmpty {
            parts.append(rate.map { "\($0.formatted(.number.precision(.fractionLength(1...2)))) g/s" } ?? "No flow sample")
        }
        return parts.joined(separator: " · ")
    }
}

func tenths(_ value: Int) -> String {
    (Double(value) / 10).formatted(.number.precision(.fractionLength(1)))
}
#endif
