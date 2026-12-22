#if os(iOS)
import Charts
import SwiftUI

extension View {
    @ViewBuilder func libraryToolbarTitle(_ title: LocalizedStringKey) -> some View {
        if #available(iOS 27.2, *) {
            navigationTitle(Text(title))
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbarTitleAlignment(.leading)
        } else {
            toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        libraryToolbarHeading(title)
                    }
                    .sharedBackgroundVisibility(.hidden)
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

struct WebBeanArtwork: View {
    let library: PullWebLibrary
    let beanID: String?
    let size: CGFloat
    @State private var displayed: (key: ArtworkKey, image: UIImage, cutout: Bool)?

    private struct ArtworkKey: Equatable {
        let session: UUID
        let beanID: String?
        let activePath: String?
    }

    var body: some View {
        let active = library.snapshot?.beans.first { $0.id == beanID }
        let key = ArtworkKey(session: library.sessionID, beanID: beanID, activePath: active?.artwork?.url)
        let shown = displayed?.key == key ? displayed : nil
        WebBeanArtFrame(image: shown?.image, cutout: shown?.cutout ?? false, size: size)
        .task(id: key) {
            guard let beanID, let origin = library.credential?.origin,
                  let bean = try? await library.historicalBean(beanID),
                  let artwork = bean.artwork,
                  !Task.isCancelled, library.sessionID == key.session,
                  let image = try? await PullWebAPI.thumbnail(origin: origin, path: artwork.url, cutout: bean.cutout != nil),
                  !Task.isCancelled, library.sessionID == key.session else { return }
            displayed = (key, image, bean.cutout != nil)
        }
    }
}

/// A bag's art in its fixed square, as Pull Web's lists. A cutout (a
/// transparent PNG) stands on the card itself, fitted whole inside the box
/// with a little inset, never cropped or stretched. A cover photo fills a
/// rounded tile; without art, the bag placeholder sits on the same tile.
struct WebBeanArtFrame: View {
    let image: UIImage?
    var cutout = false
    let size: CGFloat

    var body: some View {
        Group {
            if let image, cutout {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .padding(max(2, size * 0.05))
                    .frame(width: size, height: size)
                    .accessibilityIdentifier("web-bag-cutout")
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Palette.text.opacity(0.055))
                    if let image {
                        Image(uiImage: image)
                            .resizable().scaledToFill()
                            .frame(width: size, height: size)
                            .accessibilityIdentifier("web-bag-image")
                    } else {
                        Image("BeanBag").resizable().scaledToFit()
                            .frame(width: size * 0.43, height: size * 0.43)
                            .foregroundStyle(Palette.muted)
                            .accessibilityIdentifier("web-bag-placeholder")
                    }
                }
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: 12))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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
    /// On the iPad, beans open in the column beside the list.
    var selectedID: String? = nil
    var select: ((WebBean) -> Void)? = nil

    @State private var adding = false
    @State private var archived: [WebBean]?
    @State private var archiveError: String?
    @State private var archiveAttempt = 0
    @State private var editingBean: WebBean?
    @State private var newBagFor: WebBean?
    @State private var addedBean: (bean: WebBean, from: String)?
    @State private var addedBeanID: String?
    @State private var actionError: String?

    var body: some View {
        if select != nil {
            list
        } else {
            NavigationStack { list }
                .id(library.sessionID)
        }
    }

    private var list: some View {
        List {
            Section {
                WebLibraryStatus(library: library)
                if let actionError { Text(actionError).foregroundStyle(Palette.muted) }
            }
            .listRowBackground(Color.clear)
            if let beans = library.snapshot?.beans { beanSection(WebBean.lineup(beans)) }
        }
        .pullList()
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
        .sheet(isPresented: $adding) { WebBeanEditor(library: library, bean: nil) { _ in } }
        .sheet(item: $editingBean) { bean in WebBeanEditor(library: library, bean: bean) { _ in } }
        .sheet(item: $newBagFor) { bean in
            WebNewBagSheet(library: library, bean: bean) { added in
                if let select {
                    select(added)
                } else {
                    addedBean = (added, bean.id)
                    addedBeanID = added.id
                }
            }
        }
        .navigationDestination(item: $addedBeanID) { _ in
            if let addedBean { WebBeanDetail(library: library, summary: addedBean.bean, addedFrom: addedBean.from) }
        }
    }

    private var archiveList: some View {
        List {
            if let archiveError {
                Section {
                    Text(archiveError).foregroundStyle(Palette.muted)
                    Button("Retry") { archiveAttempt += 1 }
                }
                .listRowBackground(Color.clear)
            } else if let archived {
                beanSection(archived, archive: true)
            } else {
                ProgressView("Loading archived beans…").listRowBackground(Color.clear)
            }
        }
        .pullList()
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

    private func beanSection(_ beans: [WebBean], archive: Bool = false) -> some View {
        Section {
            if beans.isEmpty {
                PullEmptyState(kind: .bag, title: archive ? "No archived beans" : "No beans yet",
                               message: archive ? "Finished bags land here when you archive them." : "Add your first bag with +.")
                    .listRowBackground(Color.clear)
            }
            ForEach(beans) { bean in
                beanLink(bean)
                    // Swipe right: a new bag. Swipe left: archive, edit.
                    .swipeActions(edge: .leading) { newBagAction(bean, swipe: true) }
                    .swipeActions(edge: .trailing) {
                        archiveAction(bean, swipe: true)
                        editAction(bean, swipe: true)
                    }
                    // Long press: the same actions with plain icons.
                    .contextMenu {
                        editAction(bean)
                        newBagAction(bean)
                        archiveAction(bean)
                    }
            }
        }
    }

    @ViewBuilder private func beanLink(_ bean: WebBean) -> some View {
        if let select {
            Button { select(bean) } label: { beanRow(bean).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .listRowBackground(Palette.card.overlay(bean.id == selectedID ? Palette.selectedCard : .clear))
                .accessibilityAddTraits(bean.id == selectedID ? .isSelected : [])
        } else {
            NavigationLink { WebBeanDetail(library: library, summary: bean) } label: { beanRow(bean) }
                .listRowBackground(Palette.card)
        }
    }

    private func editAction(_ bean: WebBean, swipe: Bool = false) -> some View {
        Button { editingBean = bean } label: { Label("Edit", systemImage: "pencil") }
            .tint(swipe ? .gray : nil)
            .disabled(library.credential == nil)
    }

    private func newBagAction(_ bean: WebBean, swipe: Bool = false) -> some View {
        Button { newBagFor = bean } label: { Label("New bag", systemImage: "arrow.triangle.2.circlepath") }
            .tint(swipe ? Palette.dotGreen : nil)
            .disabled(library.credential == nil)
    }

    private func archiveAction(_ bean: WebBean, swipe: Bool = false) -> some View {
        let archive = bean.archivedAt == nil
        return Button { setArchived(bean, archive) } label: {
            Label(archive ? "Archive" : "Unarchive", systemImage: archive ? "archivebox" : "arrow.up.bin")
        }
        .tint(swipe ? Palette.crema : nil)
        .disabled(library.credential == nil)
    }

    /// Archiving is undone from the archive list, so it needs no confirmation here.
    private func setArchived(_ bean: WebBean, _ archived: Bool) {
        let session = library.sessionID
        actionError = nil
        Task {
            do { _ = try await library.setBeanArchived(bean.id, archived: archived, session: session) }
            catch { if session == library.sessionID { actionError = PullWebError.message(error) } }
        }
    }

    private func beanRow(_ bean: WebBean) -> some View {
        WebBeanRow(bean: bean) { WebBeanArtwork(library: library, beanID: bean.id, size: 52) }
    }
}

/// A Beans list row: the art, name, roaster · origin, the resting state
/// (what it made, on a finished bag), and on the right the grams left in
/// the bag ("163 g") over a thin bar of how full it is. A bag without shots
/// or brews that isn't finished has the New pill at the end of the name's
/// line; then the grams sit beside the lines under the name, centred on
/// them, and otherwise they're centred on the whole row (as Pull Web).
struct WebBeanRow<Art: View>: View {
    let bean: WebBean
    @ViewBuilder var art: Art
    /// The grams' gap to the fill bar (Pull Web: ~5 pt).
    @ScaledMetric(relativeTo: .subheadline) private var barGap: CGFloat = 5

    var body: some View {
        // With the pill on the name's line, the grams go under it, beside
        // the lines below the name; with no lines there, beside the row.
        let besideLines = bean.isNewBag && hasLines
        HStack(spacing: 12) {
            art
            // One line each, cut with an ellipsis (as Pull Web), so every
            // row is the same height: the text column takes the room left
            // and gives way; the pill and the grams keep their own width.
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(bean.name).font(.body.weight(.medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(bean.isNewBag ? "\(bean.name), New bag" : bean.name)
                    if bean.isNewBag { badge }
                }
                if besideLines {
                    HStack(spacing: 12) {
                        lines.frame(maxWidth: .infinity, alignment: .leading)
                        gramsBlock
                    }
                } else {
                    lines
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !besideLines { gramsBlock }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("web-home-bean-\(bean.id)")
    }

    private var secondary: String {
        [bean.subtitle, bean.isDecaf ? "Decaf" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Whether anything shows under the name.
    private var hasLines: Bool {
        !secondary.isEmpty || bean.finishedLine != nil || bean.rest != nil || bean.freezeNote != nil
    }

    /// Roaster · origin, and the resting state or what a finished bag made.
    @ViewBuilder private var lines: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !secondary.isEmpty {
                Text(secondary).font(.footnote).foregroundStyle(Palette.muted).lineLimit(1)
            }
            if let finished = bean.finishedLine {
                Text(finished).font(.footnote).foregroundStyle(Palette.muted).lineLimit(1)
            } else if let rest = bean.rest {
                HStack(spacing: 6) {
                    PullRestDot(rest: rest)
                    // "In its window, 15 days left · 2 days frozen" (Pull Web's list).
                    let note = rest == .frozen ? nil : bean.freezeNote
                    Text([rest.label, note].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                }
                .font(.footnote).foregroundStyle(Palette.muted)
            } else if let note = bean.freezeNote {
                Text(note.prefix(1).capitalized + note.dropFirst()).font(.footnote).foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
    }

    /// The New pill as wide as the grams and bar below it ("500 g", or the
    /// number if wider), the word centred, so all three share both edges.
    private var badge: some View {
        WidthOfFirst {
            ZStack {
                Text("500 g")
                if let left = bean.gramsLeftLabel { Text(left) }
            }
            .font(.subheadline.monospacedDigit())
            .hidden()
            PullNewBagPill(fill: true)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var gramsBlock: some View {
        if let left = bean.gramsLeftLabel { grams(left).fixedSize() }
    }

    /// "163 g" over the fill bar, phone and iPad alike. The bar is as wide
    /// as "500 g" (wider only under a wider number), so the bars line up
    /// down the list; amber at 15 % or less, as Pull Web.
    private func grams(_ left: String) -> some View {
        let tint = bean.bagIsLow ? Palette.amber : Palette.muted
        return ZStack(alignment: .trailing) {
            Text("500 g").hidden()
            Text(left).foregroundStyle(tint)
        }
        .font(.subheadline.monospacedDigit())
        .padding(.bottom, bean.bagFill == nil ? 0 : barGap + 3)
        .overlay(alignment: .bottom) {
            if let fill = bean.bagFill {
                Capsule().fill(Palette.line)
                    .overlay(alignment: .leading) {
                        GeometryReader { box in
                            Capsule().fill(bean.bagIsLow ? Palette.amber : Palette.dim)
                                .frame(width: box.size.width * fill)
                        }
                    }
                    .frame(height: 3)
                    .clipShape(Capsule())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(left.replacingOccurrences(of: " g", with: " grams") + " left")
    }
}

/// Two views: the first, hidden, sets the width (its ideal one, or the
/// second's if wider); the second is laid out at that width and sets the
/// height. A Beans row sizes its New pill to the grams column this way.
private struct WidthOfFirst: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let width = max(subviews[0].sizeThatFits(.unspecified).width, subviews[1].sizeThatFits(.unspecified).width)
        return CGSize(width: width, height: subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

private struct WebBeanPicker: View {
    let library: PullWebLibrary
    let hubID: String
    let hubName: String
    let session: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Frozen bags are off the hub: Pull Web refuses them as a pick.
        // Pull Web's Next bean list: the Beans list's order, in one list.
        let beans = WebBean.lineup((library.snapshot?.beans ?? []).filter { !$0.frozenNow })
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
                if !beans.isEmpty { section(beans: beans, selected: pick?.beanId) }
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

    private func section(beans: [WebBean], selected: String?) -> some View {
        Section {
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
    @State private var editingShot: WebShot?
    @State private var editingBrew: WebShot?
    @State private var comparing: WebShot?
    @State private var actionError: String?

    private var calendar: Calendar { library.shotCalendar }

    var body: some View {
        List {
            Section {
                modeFilter
                WebLibraryStatus(library: library)
                WebShotUndo(library: library)
                if let actionError { Text(actionError).foregroundStyle(Palette.muted) }
                if library.snapshot?.shots.isEmpty == true {
                    switch library.historyMode {
                    case .brew?:
                        PullEmptyState(kind: .cup, title: "No filter brews yet",
                                       message: "Switch the Pull tab to Brew and brew one with the scale, or add it with +.")
                    case .pull?:
                        PullEmptyState(kind: .cup, title: "No espresso yet",
                                       message: "Pull a shot on the machine, or add it with +.")
                    case nil:
                        PullEmptyState(kind: .cup, title: "Nothing yet",
                                       message: "Pull a shot on the machine, brew one in Brew mode, or add it with +.")
                    }
                }
            }
            .listRowBackground(Color.clear)
            if let snapshot = library.snapshot {
                ForEach(ShotDay.group(snapshot.shots, calendar: calendar, date: \.date)) { day in
                    Section {
                        ForEach(day.shots) { shot in
                            shotLink(shot)
                                // Swipe right: compare (shots). Swipe left: delete, edit.
                                .swipeActions(edge: .leading) { if !shot.isBrew { compareAction(shot, swipe: true) } }
                                .swipeActions(edge: .trailing) {
                                    deleteAction(shot, swipe: true)
                                    editAction(shot, swipe: true)
                                }
                                // Long press: the same actions with plain icons.
                                .contextMenu {
                                    if !shot.isBrew { compareAction(shot) }
                                    editAction(shot)
                                    deleteAction(shot)
                                }
                        }
                    } header: {
                        Text(day.title(calendar: calendar, now: now))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.muted)
                            .textCase(nil)
                    }
                }
            }
        }
        .pullList()
        .refreshable { await library.refresh() }
        .libraryToolbarTitle("Brews")
        .toolbar {
            if library.credential != nil, library.snapshot != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add", systemImage: "plus") { adding = true }
                        .labelStyle(.iconOnly)
                        .help("Add espresso or filter brew")
                        .accessibilityIdentifier("brews-add")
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
            WebAddRecord(library: library) { record in
                select?(record)
            }
        }
        .sheet(item: $editingShot) { shot in
            WebShotEditor(library: library, shot: shot, session: library.sessionID) { _ in
                Task { await library.refresh() }
            }
        }
        .sheet(item: $editingBrew) { brew in
            WebBrewEditor(library: library, brew: brew, session: library.sessionID) { _ in
                Task { await library.refresh() }
            }
        }
        .navigationDestination(isPresented: Binding(get: { comparing != nil }, set: { if !$0 { comparing = nil } })) {
            if let comparing { WebComparePage(library: library, original: comparing) }
        }
    }

    @ViewBuilder private func shotLink(_ shot: WebShot) -> some View {
        if let select {
            Button { select(shot) } label: { row(shot).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .listRowBackground(Palette.card.overlay(shot.id == selectedID ? Palette.selectedCard : .clear))
                .accessibilityAddTraits(shot.id == selectedID ? .isSelected : [])
                .accessibilityIdentifier("web-shot-\(shot.id)")
        } else {
            NavigationLink { WebHistoryDetail(library: library, summary: shot) } label: { row(shot) }
                .listRowBackground(Palette.card)
                .accessibilityIdentifier("web-shot-\(shot.id)")
        }
    }

    private func compareAction(_ shot: WebShot, swipe: Bool = false) -> some View {
        Button { comparing = shot } label: { Label("Compare", systemImage: "chart.xyaxis.line") }
            .tint(swipe ? Palette.crema : nil)
    }

    /// All · Espresso · Filter: one list, read again from `/brews?mode=`.
    private var modeFilter: some View {
        Picker("Show", selection: Binding(get: { library.historyMode }, set: { mode in
            Task { await library.setHistoryMode(mode) }
        })) {
            Text("All").tag(nil as PullMode?)
            ForEach(PullMode.allCases, id: \.self) { Text($0.kindTitle).tag(Optional($0)) }
        }
        .pickerStyle(.segmented)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .accessibilityIdentifier("brews-filter")
        .sensoryFeedback(.selection, trigger: library.historyMode)
    }

    private func editAction(_ shot: WebShot, swipe: Bool = false) -> some View {
        Button { if shot.isBrew { editingBrew = shot } else { editingShot = shot } } label: { Label("Edit", systemImage: "pencil") }
            .tint(swipe ? .gray : nil)
            .disabled(library.changingShot || library.credential == nil)
    }

    /// No confirmation: the latest deletion can be undone from the top of the list.
    private func deleteAction(_ shot: WebShot, swipe: Bool = false) -> some View {
        Button(role: .destructive) { delete(shot) } label: { Label("Delete", systemImage: "trash") }
            // The app's tint (Ink) would otherwise override the destructive red;
            // in the long-press menu the destructive role colours it.
            .tint(swipe ? .red : nil)
            .disabled(library.changingShot || library.credential == nil)
    }

    private func delete(_ shot: WebShot) {
        let session = library.sessionID
        actionError = nil
        Task {
            do { try await library.deleteShot(shot, session: session) }
            catch is CancellationError {}
            catch { if session == library.sessionID { actionError = PullWebError.message(error) } }
        }
    }

    /// A shot: "28.6 s · 36.2 g". A brew: "3:22 · 250 g · 1:16.7".
    static func details(_ shot: WebShot) -> String {
        if shot.isBrew {
            let time = shot.durationDs.map(brewClock)
            let water = shot.waterDg.map { "\(brewWater($0)) g" }
            let ratio = (shot.ratio ?? brewRatio(waterDg: shot.waterDg, doseDg: shot.doseDg)).map(brewRatioText)
            return [time, water, ratio].compactMap { $0 }.joined(separator: " · ")
        }
        let duration = shot.durationDs.map { "\(tenths($0)) s" }
        let yield = shot.yieldDg.map { "\(tenths($0)) g" }
        return [duration, yield].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(_ shot: WebShot) -> some View {
        HStack(spacing: 12) {
            WebBeanArtwork(library: library, beanID: shot.bean?.id, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(shot.name).font(.body.weight(.medium))
                Text(library.shotDate(shot.date, includeDay: false))
                    .font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityLabel(library.shotDate(shot.date))
                let details = Self.details(shot)
                HStack(spacing: 5) {
                    WebHistoryGlyph(brew: shot.isBrew)
                    if !details.isEmpty {
                        Text(details).font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted)
                    }
                }
            }
            Spacer(minLength: 4)
            if let rating = shot.rating {
                Text("\(rating)/5").font(.footnote.monospacedDigit()).foregroundStyle(Palette.crema)
                    .accessibilityLabel("Rating \(rating) of 5")
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WebShotUndo: View {
    let library: PullWebLibrary
    var beanID: String? = nil

    var body: some View {
        if let shot = library.recentlyDeletedShot, beanID == nil || shot.bean?.id == beanID {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("\(shot.isBrew ? "Deleted brew" : "Deleted shot"): \(shot.name)").foregroundStyle(Palette.muted)
                    Spacer(minLength: 8)
                    if library.changingShot { ProgressView("Restoring…") }
                    else {
                        Button("Undo", systemImage: "arrow.uturn.backward") {
                            Task { await library.restoreLastDeletedShot() }
                        }
                        .pullGlassButton()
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
            ProgressView("Loading from Pull Web…")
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
    @State private var inspected: Double?

    private struct EditPresentation: Identifiable {
        let id = UUID()
        let shot: WebShot
        let session: UUID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if library.credential != nil {
                    let detail = shot ?? summary
                    header(detail)
                    if let deleteError { Text(deleteError).foregroundStyle(Palette.muted) }
                    if deleting { ProgressView("Deleting shot…") }
                    curveCard(detail)
                    metrics(detail)
                } else {
                    Text("Pair again to view shots.").foregroundStyle(Palette.muted)
                }
            }
            .pullDetailPage(maxWidth: 820)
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

    /// The shot's numbers first, as labelled columns (the Fitness summary's
    /// pattern), then when and the drops to rate it in place, then the bean as a link (Pull Web's order).
    private func header(_ detail: WebShot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            shotStats(detail)
            HStack(spacing: 8) {
                Text(library.shotDate(detail.date)).font(.footnote).foregroundStyle(Palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                PullQuickRating(rating: detail.rating) { rating in
                    // Shots here are on the server already, so this is a plain
                    // PATCH: the hub only ever patches bean and yield.
                    let session = library.sessionID
                    let updated = try await library.editShot(id: detail.id, patch: WebShotPatch(rating: .some(rating)),
                                                             session: session)
                    if session == library.sessionID, updated.id == summary.id { shot = updated }
                }
            }
            beanCard(detail)
        }
    }

    private func shotStats(_ detail: WebShot) -> some View {
        var stats: [PullStat] = []
        if let duration = detail.durationDs {
            stats.append(PullStat(title: "Time", value: Double(duration) / 10, unit: "s",
                                  note: detail.preBrew.map { "pre-brew \(shotTime($0.in + $0.out)) s" },
                                  spoken: "seconds"))
        }
        if let yield = detail.yieldDg {
            stats.append(PullStat(title: "Yield", value: Double(yield) / 10, unit: "g",
                                  note: detail.targetG.map { "goal \(wholeGrams($0)) g" }, spoken: "grams"))
        }
        let ratio = detail.ratio ?? {
            guard let yield = detail.yieldDg, let dose = detail.doseDg, dose > 0 else { return nil }
            return Double(yield) / Double(dose)
        }()
        if let ratio {
            stats.append(PullStat(title: "Ratio", value: ratio, lead: "1:",
                                  note: detail.doseDg.map { "\(tenths($0)) g in" }, spoken: "ratio 1 to"))
        }
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { index, stat in
                if index > 0 {
                    Palette.line.frame(width: 1).padding(.vertical, 2).padding(.trailing, 14)
                }
                stat.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func beanCard(_ detail: WebShot) -> some View {
        let row = HStack(spacing: 14) {
            WebBeanArtwork(library: library, beanID: detail.bean?.id, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(detail.name).font(.headline)
                if let roaster = detail.bean?.roaster, !roaster.isEmpty {
                    Text(roaster).font(.subheadline).foregroundStyle(Palette.muted)
                }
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
        GroupBox("Shot curve") {
            VStack(alignment: .leading, spacing: 12) {
                if loading {
                    ProgressView("Loading shot detail…").padding(.vertical, 6)
                } else if let error {
                    Text(error).foregroundStyle(Palette.muted)
                    Button("Retry") { attempt += 1 }
                } else if let curve {
                    curveSection(curve)
                } else {
                    Text("No curve for this shot.").foregroundStyle(Palette.muted)
                }
            }
            .padding(.top, 4)
        }
        .groupBoxStyle(PullCardStyle())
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
        VStack(alignment: .leading, spacing: 16) {
            // Always shown: every shot has a Source line.
            do {
                PullSection("Recipe") {
                    if let dose = shot.doseDg { LabeledContent("Dose", value: "\(tenths(dose)) g") }
                    if let target = shot.targetG { LabeledContent("Goal", value: "\(wholeGrams(target)) g") }
                    if let ratio = shot.ratio { LabeledContent("Ratio", value: "1 : " + ratio.formatted(.number.precision(.fractionLength(0...1)))) }
                    if let grind = shot.grind, !grind.isEmpty {
                        LabeledContent("Grind") {
                            Text("\(grind)\(Text(shot.grinder?.name.map { " · \($0)" } ?? "").foregroundStyle(Palette.muted))")
                        }
                    } else if let grinder = shot.grinder?.name {
                        LabeledContent("Grinder", value: grinder)
                    }
                    if let prep = shot.prep, !prep.isEmpty {
                        LabeledContent("Puck prep") {
                            VStack(alignment: .trailing, spacing: 3) {
                                ForEach(Array(prep.enumerated()), id: \.offset) { _, step in
                                    Text("\(step.name ?? "Unknown tool")\(Text(step.setting.isEmpty ? "" : " \(step.setting)").foregroundStyle(Palette.muted))")
                                }
                            }
                        }
                    }
                    if let machine = shot.machine?.name, !machine.isEmpty { LabeledContent("Machine", value: machine) }
                    if let pre = shot.preBrew { LabeledContent("Pre-brew", value: "\(shotTime(pre.in)) + \(shotTime(pre.out)) s") }
                    if let current = shot.boiler?.current {
                        LabeledContent("Boiler") {
                            Text("\(shotTime(current)) °C\(Text(shot.boiler?.target.map { " (target \(shotTime($0)))" } ?? "").foregroundStyle(Palette.muted))")
                        }
                    } else if let target = shot.boiler?.target {
                        LabeledContent("Boiler target", value: "\(shotTime(target)) °C")
                    }
                    LabeledContent("Source", value: shot.sourceLabel)
                    if let ended = shot.endedLabel { LabeledContent("Ended", value: ended) }
                }
            }
            if let note = shot.note, !note.isEmpty {
                GroupBox("Note") { Text(note).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2) }
                    .groupBoxStyle(PullCardStyle())
            }
        }
    }

    @ViewBuilder
    private func curveSection(_ curve: WebCurve) -> some View {
        let weight = curve.points
        let flow = curve.flowPoints.map { ShotSample(seconds: $0.seconds, grams: $0.gramsPerSecond) }
        let hasWeight = (weight.first?.seconds ?? 0) < (weight.last?.seconds ?? 0)
        let hasFlow = (flow.first?.seconds ?? 0) < (flow.last?.seconds ?? 0)
        let end = max(weight.last?.seconds ?? 0, flow.last?.seconds ?? 0, 1)
        let domain = 0...end
        let markers = curveMarkers(curve, end: end)

        if hasWeight || hasFlow {
            if hasWeight {
                PullCurvePlot(title: "Weight", unit: "g", lines: [PullCurveLine(id: "weight", label: "Weight", samples: weight)],
                              markers: markers, domain: domain, selection: $inspected)
                    .accessibilityIdentifier("web-shot-curve")
            }
            if hasFlow {
                PullCurvePlot(title: "Flow", unit: "g/s", lines: [PullCurveLine(id: "flow", label: "Flow", samples: flow)],
                              markers: markers, domain: domain, selection: $inspected, height: 150)
            } else {
                Text("Flow curve unavailable.").font(.footnote).foregroundStyle(Palette.muted)
            }
            Text(readout(weight: hasWeight ? weight : [], flow: hasFlow ? flow : []) ?? "Tap or drag across a chart to inspect")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .accessibilityIdentifier("web-curve-inspection")
        } else {
            Text("Too few samples to draw a curve.").foregroundStyle(Palette.muted)
        }

        PullRows {
            if let firstDrops = curve.firstDropsDs {
                LabeledContent("First drops", value: "\(tenths(firstDrops)) s")
            }
            flowMetric("Mean flow", curve.meanFlow)
            flowMetric("Peak flow", curve.peakFlow)
            flowMetric("Flow at the end", curve.endFlow)
        }

        CurveSamplesLine(received: curve.samplesReceived ?? weight.count, total: curve.samplesTotal)
    }

    /// First drops and the stop, as Pull Web marks them, and where the goal was reached.
    private func curveMarkers(_ curve: WebCurve, end: Double) -> [PullCurveMarker] {
        var markers: [PullCurveMarker] = []
        if let drops = curve.firstDropsSeconds, let ds = curve.firstDropsDs {
            markers.append(PullCurveMarker(time: drops, label: "First drops \(tenths(ds)) s"))
        }
        if let ds = shot?.durationDs, ds > 0, Double(ds) / 10 < end - 0.5 {
            markers.append(PullCurveMarker(time: Double(ds) / 10, label: "Stop \(tenths(ds)) s"))
        }
        if let goal = curve.goalSeconds(shot?.targetG), let target = shot?.targetG,
           markers.allSatisfy({ abs($0.time - goal) > 0.3 }) {
            markers.append(PullCurveMarker(time: goal, label: "\(target) g"))
        }
        return markers
    }

    private func readout(weight: [ShotSample], flow: [ShotSample]) -> String? {
        guard let time = inspected else { return nil }
        var parts = ["\(time.formatted(.number.precision(.fractionLength(1)))) s"]
        if let grams = pullCurveValue(weight, at: time) { parts.append("\(grams.formatted(.number.precision(.fractionLength(1)))) g") }
        if let rate = pullCurveValue(flow, at: time) { parts.append("\(rate.formatted(.number.precision(.fractionLength(1)))) g/s") }
        return parts.joined(separator: " · ")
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

func tenths(_ value: Int) -> String {
    (Double(value) / 10).formatted(.number.precision(.fractionLength(1)))
}
/// The line under a shot's or a brew's curve (`CurveSamples`): footnote,
/// muted, the loss over Bluetooth after the app's amber problem mark.
struct CurveSamplesLine: View {
    let received: Int
    let total: Int?

    var body: some View {
        let line = CurveSamples(received: received, total: total)
        Group {
            if let lost = line.lost {
                Text("\(line.count) · \(Text(Image(systemName: "exclamationmark.triangle.fill")).foregroundStyle(Palette.amber)) \(lost)")
            } else {
                Text(line.count)
            }
        }
        .font(.footnote).foregroundStyle(Palette.muted)
        .accessibilityLabel([line.count, line.lost].compactMap { $0 }.joined(separator: ", "))
    }
}

#endif
