#if os(iOS)
import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

struct WebBeanDetail: View {
    let library: PullWebLibrary
    let summary: WebBean
    /// Just added as a new bag of this one: shows "New bag added · Undo".
    var addedFrom: String? = nil
    @Environment(\.dismiss) private var dismissPage
    @State private var showsAdded = true
    @State private var undoing = false
    @State private var detail: WebBean?
    @State private var shots: [WebShot]?
    /// The cursor for the bean's older shots and brews; nil at the end.
    @State private var historyNext: String?
    @State private var loadingMore = false
    @State private var moreError: String?
    @State private var detailError: String?
    @State private var historyError: String?
    @State private var editing = false
    @State private var reload = 0
    @State private var photoItem: PhotosPickerItem?
    @State private var importingCutout = false
    @State private var confirming: Change?
    @State private var working: String?
    @State private var changeError: String?
    @State private var needsReadback = false
    @State private var buyingNewBag = false
    @State private var newBag: WebBean?
    @State private var newBagID: String?
    @State private var viewing: PhotoStart?
    /// "Frozen" / "Thawed" for a moment after the quick freezer button.
    @State private var doneNote: String?
    /// The photo on screen in the viewer, so closing zooms back into its tile.
    @State private var shownPhoto = ""
    @Namespace private var photoZoom

    private struct PhotoStart: Identifiable { let id: String }

    private enum Change {
        case archive(Bool)
        case removePhoto(String)
        case removeCutout

        var title: String {
            switch self {
            case .archive(true): "Archive bean"
            case .archive(false): "Unarchive bean"
            case .removePhoto: "Remove photo"
            case .removeCutout: "Remove cutout"
            }
        }

        var explanation: String {
            switch self {
            case .archive(true): "This bean leaves the Ready carousel. Its brews stay in your history."
            case .archive(false): "This bean returns to your active beans and the Ready carousel."
            case .removePhoto: "This photo will be removed from the bean."
            case .removeCutout: "Ready will use the cover photo if one is available."
            }
        }

        var destructive: Bool {
            switch self {
            case .archive: false
            case .removePhoto, .removeCutout: true
            }
        }
    }

    private var canChange: Bool {
        detail != nil && working == nil && !needsReadback && library.credential != nil
    }

    var body: some View {
        let bean = detail ?? summary
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(bean)
                figures(bean)
                if let detailError {
                    Text(detailError).foregroundStyle(Palette.muted)
                    Button("Retry") { reload += 1 }
                } else if detail == nil {
                    ProgressView("Loading bean…")
                }
                if let working { ProgressView(working).frame(maxWidth: .infinity) }
                if let changeError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(changeError).foregroundStyle(Palette.muted)
                        if needsReadback { Button("Refresh bean") { reload += 1 } }
                    }
                }
                bag(bean)
                if let note = bean.note, !note.isEmpty {
                    GroupBox("Note") { Text(note).frame(maxWidth: .infinity, alignment: .leading) }
                        .groupBoxStyle(PullCardStyle())
                }
                originCard(bean)
                if let origin = library.credential?.origin, detail != nil {
                    photos(bean, origin: origin)
                    cutout(bean, origin: origin)
                }
                shotHistory
            }
            .pullDetailPage()
        }
        .background(Palette.background)
        .navigationTitle("Bean")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // Edit, Freeze/Thaw, New bag and Archive, in Pull Web's order.
                    Button("Edit", systemImage: "pencil") { editing = true }
                        .disabled(!canChange)
                    if let action = bean.freezeAction {
                        Button(action.title, systemImage: action.systemImage) { setFrozen(bean, action) }
                            .help(action.help)
                            .accessibilityLabel(action.title)
                            .disabled(!canChange)
                    }
                    Button("New bag", systemImage: "arrow.triangle.2.circlepath") { buyingNewBag = true }
                        .help("A new bag of this coffee")
                        .disabled(!canChange)
                    Button(bean.archivedAt == nil ? "Archive bean" : "Unarchive bean",
                           systemImage: bean.archivedAt == nil ? "archivebox" : "arrow.up.bin") {
                        confirming = .archive(bean.archivedAt == nil)
                    }
                    .disabled(!canChange)
                }
            }
        }
        .confirmationDialog(confirming?.title ?? "", isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } }
        ), titleVisibility: .visible, presenting: confirming) { change in
            Button(change.title, role: change.destructive ? .destructive : nil) { apply(change) }
        } message: { change in
            Text(change.explanation)
        }
        .fileImporter(isPresented: $importingCutout, allowedContentTypes: [.png, .webP]) { result in
            uploadCutout(result)
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            perform("Adding photo…") { credential in
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw BeanImageError.unreadable
                }
                let jpeg = try await Task.detached(priority: .userInitiated) { try BeanUploadImage.photo(data) }.value
                return try await PullWebAPI.uploadBeanPhoto(credential, id: summary.id, data: jpeg, cutout: false)
            }
        }
        .sheet(isPresented: $editing) {
            if let detail { WebBeanEditor(library: library, bean: detail) { self.detail = $0 } }
        }
        .sheet(isPresented: $buyingNewBag) {
            WebNewBagSheet(library: library, bean: bean) { added in
                newBag = added
                newBagID = added.id
            }
        }
        .fullScreenCover(item: $viewing) { start in
            if let origin = library.credential?.origin {
                // The system zoom: out of the tapped tile, and back into the
                // shown photo's tile on a swipe down or pinch, as in Photos.
                BeanPhotoViewer(origin: origin, photos: bean.photos ?? [], title: bean.name, current: $shownPhoto)
                    .navigationTransition(.zoom(sourceID: shownPhoto, in: photoZoom))
            }
        }
        .navigationDestination(item: $newBagID) { _ in
            if let newBag { WebBeanDetail(library: library, summary: newBag, addedFrom: summary.id) }
        }
        .overlay(alignment: .bottom) {
            if let doneNote {
                DoneToast(text: doneNote)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: doneNote) {
                        do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
                        withAnimation { self.doneNote = nil }
                    }
            } else if addedFrom != nil, showsAdded {
                NewBagToast(undo: undoNewBag, busy: undoing)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task {
                        do { try await Task.sleep(for: .seconds(8)) } catch { return }
                        if !undoing { withAnimation { showsAdded = false } }
                    }
            }
        }
        .task(id: reload) {
            await load()
        }
    }

    /// The big figures under the header, as Pull Web's bean page: the
    /// espresso recipe (dose, target, the last shot's grind) and the latest
    /// filter brew's dose, water and grind, each under a small heading.
    @ViewBuilder private func figures(_ bean: WebBean) -> some View {
        let brew = bean.lastBrew
        if bean.showsEspressoFigures || brew != nil {
            VStack(alignment: .leading, spacing: 16) {
                if bean.showsEspressoFigures {
                    BeanFigureGroup(title: "Espresso", context: nil, figures: [
                        .init(label: "Dose", value: bean.doseDg.map(tenths), unit: "g"),
                        .init(label: "Target", value: bean.targetG.map(String.init), unit: "g"),
                        .init(label: "Grind", value: bean.lastGrind, unit: nil),
                    ])
                }
                if let brew {
                    BeanFigureGroup(title: "Filter", context: brewContext(brew), figures: [
                        .init(label: "Dose", value: brew.doseDg.map(tenths), unit: "g"),
                        .init(label: "Water", value: brew.waterDg.map(brewWater), unit: "g"),
                        .init(label: "Grind", value: brew.grind, unit: nil),
                    ])
                }
            }
            .padding(.bottom, 4)
        }
    }

    /// "Origami, Today": the brewer and the brew's day, as the brew lists say it.
    private func brewContext(_ brew: WebBean.LastBrew) -> String {
        let calendar = library.shotCalendar
        let date = Date(timeIntervalSince1970: TimeInterval(brew.at))
        let day = ShotDay<WebShot>(id: calendar.startOfDay(for: date), shots: []).title(calendar: calendar, now: .now)
        return [brew.brewer, day].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
    }

    /// Always shown: it holds the Rating row.
    private func bag(_ bean: WebBean) -> some View {
        PullSection("Bag") {
            if let roasted = roastedLabel(bean) { LabeledContent("Roasted", value: roasted) }
            if let level = bean.roastLevel { LabeledContent("Roast", value: level.capitalized) }
            if let type = bean.roastingTypeLabel { LabeledContent("Roast type", value: type) }
            if let rest = bean.rest, let age = bean.restAge, let window = bean.restDays {
                PullRestTimeline(rest: rest, age: age, window: window)
            } else if let rest = bean.restDays, rest.count == 2 {
                LabeledContent("Rest window", value: "\(rest[0])–\(rest[1]) days")
            }
            if let frozen = frozenLabel(bean) { LabeledContent("Frozen", value: frozen) }
            if let bag = bean.bagG { LabeledContent("Bag size", value: "\(bag) g") }
            if let price = bean.priceLabel { LabeledContent("Price", value: price) }
            // Always shown, to rate in place (Pull Web's quick rating).
            LabeledContent("Rating") {
                PullQuickRating(rating: bean.rating.flatMap { (1...5).contains($0) ? $0 : nil }) { rating in
                    let updated = try await library.rateBean(summary.id, rating: rating, session: library.sessionID)
                    if updated.id == summary.id { detail = updated }
                }
                .disabled(detail == nil || library.credential == nil)
            }
            if let left = bean.leftLine { LabeledContent("Left", value: left) }
            if let url = shopURL(bean) {
                LabeledContent("Shop") {
                    Link(destination: url) {
                        Text(displayURL(url)).lineLimit(1).truncationMode(.middle)
                    }
                    .foregroundStyle(Palette.crema)
                }
            }
        }
    }

    /// Where the coffee is from, as Pull Web's Origin card: only the set
    /// rows, then the cup score; hidden when nothing is set.
    @ViewBuilder private func originCard(_ bean: WebBean) -> some View {
        let details = bean.originDetails
        if !details.isEmpty || bean.cupScoreLabel != nil {
            PullSection("Origin") {
                ForEach(details, id: \.label) { LabeledContent($0.label, value: $0.value) }
                if let score = bean.cupScoreLabel { LabeledContent("Cup score", value: score) }
            }
        }
    }

    private func header(_ bean: WebBean) -> some View {
        HStack(alignment: .center, spacing: 16) {
            if let origin = library.credential?.origin {
                PullCarouselArtwork(bean: bean, origin: origin, size: 88)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let tag = bean.tag {
                    Text(tag).font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Palette.card, in: Capsule())
                        .overlay { Capsule().strokeBorder(Palette.cardBorder) }
                }
                Text(bean.name).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !bean.subtitle.isEmpty { Text(bean.subtitle).foregroundStyle(Palette.muted) }
                if !bean.flavours.isEmpty { PullFlavourChips(notes: bean.flavours).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private func shopURL(_ bean: WebBean) -> URL? {
        guard let raw = bean.url, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }

    /// "16 Nov · 25 days ago", as Pull Web's bean page.
    private func roastedLabel(_ bean: WebBean) -> String? {
        guard let raw = bean.roastDate else { return nil }
        guard let roasted = WebBean.day(raw) else { return raw }
        let day = roasted.formatted(.dateTime.day().month(.abbreviated))
        let today = Calendar.current.startOfDay(for: .now)
        switch Calendar.current.dateComponents([.day], from: roasted, to: today).day {
        case 0: return "\(day) · today"
        case 1: return "\(day) · 1 day ago"
        case let n? where n > 1: return "\(day) · \(n) days ago"
        default: return day
        }
    }

    private func photos(_ bean: WebBean, origin: URL) -> some View {
        let photos = bean.photos ?? []
        return GroupBox {
            if photos.isEmpty {
                Text("No photos yet.").foregroundStyle(Palette.muted).padding(.vertical, 6)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 160), spacing: 8)], spacing: 8) {
                    ForEach(photos) { photo in
                        let isCover = photo.recordID.map { $0 == bean.cover?.recordID } ?? false
                        Button {
                            shownPhoto = photo.id
                            viewing = PhotoStart(id: photo.id)
                        } label: {
                            BeanDetailPhoto(origin: origin, path: photo.url, label: isCover ? "Cover photo" : "Bean photo")
                                .matchedTransitionSource(id: photo.id, in: photoZoom) { source in
                                    source.clipShape(.rect(cornerRadius: 12, style: .continuous))
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if isCover {
                                        Text("Cover").font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 7).padding(.vertical, 3)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .padding(6)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let id = photo.recordID, canChange {
                                if !isCover {
                                    Button("Set as cover", systemImage: "star") {
                                        perform("Setting cover…") {
                                            try await PullWebAPI.makeBeanCover($0, beanID: bean.id, photoID: id)
                                            return nil
                                        }
                                    }
                                }
                                Button("Remove photo", systemImage: "trash", role: .destructive) {
                                    confirming = .removePhoto(id)
                                }
                            }
                        }
                        .accessibilityHint("Opens the photo. Touch and hold for options.")
                    }
                }
                .padding(.vertical, 6)
            }
        } label: {
            cardHeader("Photos") {
                PhotosPicker(selection: $photoItem, matching: .images, preferredItemEncoding: .current) {
                    Label("Add photo", systemImage: "plus")
                }
                .disabled(!canChange)
            }
        }
        .groupBoxStyle(PullCardStyle())
    }

    private func cutout(_ bean: WebBean, origin: URL) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if let cutout = bean.cutout {
                    BeanDetailPhoto(origin: origin, path: cutout.url, label: "Bag cutout", cutout: true)
                        .frame(maxWidth: 140)
                        .contextMenu {
                            if canChange {
                                Button("Replace cutout", systemImage: "arrow.triangle.2.circlepath") { importingCutout = true }
                                Button("Remove cutout", systemImage: "trash", role: .destructive) { confirming = .removeCutout }
                            }
                        }
                        .accessibilityHint("Touch and hold for options.")
                }
                Text(bean.cutout == nil
                     ? "The bag on Ready and the hub. Add a transparent PNG or WebP."
                     : "The bag on Ready and the hub. Touch and hold to replace or remove it.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            .padding(.vertical, 6)
        } label: {
            cardHeader("Cutout") {
                if bean.cutout == nil {
                    Button("Add cutout", systemImage: "plus") { importingCutout = true }
                        .disabled(!canChange)
                }
            }
        }
        .groupBoxStyle(PullCardStyle())
    }

    /// A card title with an action at the trailing edge, as Pull Web's `.section-head`.
    private func cardHeader<Accessory: View>(_ title: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            accessory()
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.crema)
                .frame(minWidth: 44, minHeight: 32, alignment: .trailing)
                .accessibilityRemoveTraits(.isHeader)
        }
    }

    /// "1 Dec – 8 Dec · 7 days", or "Since 1 Dec · 3 days" while still frozen.
    private func frozenLabel(_ bean: WebBean) -> String? {
        guard let freeze = bean.freeze, let from = WebBean.day(freeze.from) else { return nil }
        let short = { (date: Date) in date.formatted(.dateTime.day().month(.abbreviated)) }
        let span: String
        if let until = WebBean.day(freeze.until) { span = "\(short(from)) – \(short(until))" }
        else if bean.frozenNow { span = "Since \(short(from))" }
        else { span = "From \(short(from))" }
        switch bean.frozenDays {
        case 0: return span
        case 1: return "\(span) · 1 day"
        case let n: return "\(span) · \(n) days"
        }
    }

    private func undoNewBag() {
        let session = library.sessionID
        undoing = true
        changeError = nil
        Task {
            defer { undoing = false }
            do {
                try await library.discardNewBag(summary.id, session: session)
                dismissPage()
            } catch {
                if session == library.sessionID {
                    showsAdded = false
                    changeError = PullWebError.message(error)
                }
            }
        }
    }

    /// The quick freezer button: Freeze goes in today, Thaw comes out today.
    private func setFrozen(_ bean: WebBean, _ action: WebBean.FreezeAction) {
        guard canChange, let fields = bean.freezeFields(action) else { return }
        let session = library.sessionID
        working = action == .freeze ? "Freezing…" : "Thawing…"
        changeError = nil
        Task {
            defer { working = nil }
            do {
                detail = try await library.saveBean(id: summary.id, fields: fields, session: session)
                withAnimation { doneNote = action.done }
                AccessibilityNotification.Announcement(action.done).post()
            } catch is CancellationError {
            } catch {
                if session == library.sessionID { changeError = PullWebError.message(error) }
            }
        }
    }

    private func apply(_ change: Change) {
        switch change {
        case .archive(let archived):
            guard canChange else { return }
            let session = library.sessionID
            working = archived ? "Archiving…" : "Unarchiving…"
            changeError = nil
            Task {
                defer { working = nil }
                do { detail = try await library.setBeanArchived(summary.id, archived: archived, session: session) }
                catch { if session == library.sessionID { changeError = PullWebError.message(error) } }
            }
        case .removePhoto(let id):
            perform("Removing photo…") {
                try await PullWebAPI.removeBeanPhoto($0, id: id)
                return nil
            }
        case .removeCutout:
            perform("Removing cutout…") {
                try await PullWebAPI.removeBeanCutout($0, id: summary.id)
                return nil
            }
        }
    }

    private func uploadCutout(_ result: Result<URL, Error>) {
        perform("Uploading cutout…") { credential in
            let url = try result.get()
            let data = try await Task.detached(priority: .userInitiated) {
                try BeanUploadImage.cutout(url)
            }.value
            return try await PullWebAPI.uploadBeanPhoto(credential, id: summary.id, data: data, cutout: true)
        }
    }

    private func perform(_ progress: String, _ action: @escaping (PullWebCredential) async throws -> String?) {
        guard canChange else { return }
        let session = library.sessionID
        working = progress
        changeError = nil
        Task {
            defer { working = nil }
            do {
                let warning = try await library.withCredential(session: session, action)
                do {
                    detail = try await library.reloadBean(summary.id, session: session)
                    if warning == "no_transparency" { changeError = "The uploaded cutout has no transparent pixels." }
                } catch {
                    guard session == library.sessionID else { return }
                    needsReadback = true
                    changeError = "The change was saved. Refresh the bean to see it."
                }
            } catch {
                guard session == library.sessionID else { return }
                if error is URLError || (error as? PullWebError).map(Self.needsConfirmation) == true {
                    needsReadback = true
                    changeError = "Could not confirm the change. Refresh the bean before trying again."
                } else {
                    changeError = (error as? BeanImageError)?.localizedDescription ?? PullWebError.message(error)
                }
            }
        }
    }

    private static func needsConfirmation(_ error: PullWebError) -> Bool {
        switch error {
        case .invalidResponse: true
        case .status(let status): status >= 500
        default: false
        }
    }

    private var shotHistory: some View {
        GroupBox("Recent brews") {
            if let historyError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(historyError).foregroundStyle(Palette.muted)
                    Button("Retry") { reload += 1 }
                }
                .padding(.vertical, 6)
            } else if let shots {
                let kept = shots.filter { !library.deletedShotIDs.contains($0.id) }
                let visible = library.restoredShots.values.filter { $0.bean?.id == summary.id }
                    .reduce(kept) { library.recentShots($0, inserting: $1, limit: .max, filtered: false) }
                WebShotUndo(library: library, beanID: summary.id)
                if visible.isEmpty {
                    Text("No brews with this bean yet.").foregroundStyle(Palette.muted).padding(.vertical, 6)
                }
                PullRows {
                    ForEach(visible) { shot in
                        NavigationLink {
                            if shot.isBrew { WebBrewDetail(library: library, summary: shot) }
                            else { WebShotDetail(library: library, summary: shot) }
                        } label: {
                            if shot.isBrew { brewRow(shot) } else { historyRow(shot) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bean-history-\(shot.id)")
                    }
                }
                if historyNext != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        if loadingMore {
                            ProgressView("Loading older…")
                        } else {
                            Button("Show older", systemImage: "chevron.down") { Task { await loadMore() } }
                                .pullGlassButton()
                        }
                        if let moreError { Text(moreError).font(.footnote).foregroundStyle(Palette.muted) }
                    }
                    .padding(.vertical, 6)
                }
            } else {
                ProgressView("Loading brews…").padding(.vertical, 6)
            }
        }
        .groupBoxStyle(PullCardStyle())
    }

    /// Day over time on the left, shot time over yield and grind on the
    /// right: the grind is what changes between shots of one bag.
    private func historyRow(_ shot: WebShot) -> some View {
        let calendar = library.shotCalendar
        let day = ShotDay<WebShot>(id: calendar.startOfDay(for: shot.date), shots: []).title(calendar: calendar, now: .now)
        let time = library.shotDate(shot.date, includeDay: false)
        let details = [shot.yieldDg.map { "\(tenths($0)) g" }, shot.grind.flatMap { $0.isEmpty ? nil : "grind \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day)
                HStack(spacing: 6) {
                    Text(time).foregroundStyle(Palette.muted)
                    if let rating = shot.rating {
                        Text("\(rating)/5").foregroundStyle(Palette.crema)
                            .accessibilityLabel("Rating \(rating) of 5")
                    }
                }
                .font(.footnote)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(shot.durationDs.map { "\(tenths($0)) s" } ?? "—")
                if !details.isEmpty {
                    Text(details).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1)
            .monospacedDigit()
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.dim)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// A filter brew on the bean's page: the same day and time on the left,
    /// and on the right the Brews tab's line with the dripper
    /// ("3:22 · 250 g · 1:16.7"), the brewer and grind under it.
    private func brewRow(_ brew: WebShot) -> some View {
        let calendar = library.shotCalendar
        let day = ShotDay<WebShot>(id: calendar.startOfDay(for: brew.date), shots: []).title(calendar: calendar, now: .now)
        let time = library.shotDate(brew.date, includeDay: false)
        let line = WebShotList.details(brew)
        let setup = [brew.brewer?.name, brew.grind.flatMap { $0.isEmpty ? nil : "grind \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day)
                HStack(spacing: 6) {
                    Text(time).foregroundStyle(Palette.muted)
                    if let rating = brew.rating {
                        Text("\(rating)/5").foregroundStyle(Palette.crema)
                            .accessibilityLabel("Rating \(rating) of 5")
                    }
                }
                .font(.footnote)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 5) {
                    WebHistoryGlyph(brew: true)
                    Text(line.isEmpty ? "—" : line)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Filter brew, \(line)")
                if !setup.isEmpty {
                    Text(setup).font(.footnote).foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1)
            .monospacedDigit()
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold)).foregroundStyle(Palette.dim)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func loadMore() async {
        guard let before = historyNext, !loadingMore else { return }
        let session = library.sessionID
        loadingMore = true
        moreError = nil
        defer { loadingMore = false }
        do {
            let page = try await library.withCredential(session: session) {
                try await PullWebAPI.beanHistory($0, id: summary.id, before: before)
            }
            guard !Task.isCancelled, session == library.sessionID, historyNext == before else { return }
            let known = Set((shots ?? []).map(\.id))
            shots = (shots ?? []) + page.brews.filter { !known.contains($0.id) }
            historyNext = page.next
        } catch {
            if !Task.isCancelled, session == library.sessionID { moreError = PullWebError.message(error) }
        }
    }

    private func load() async {
        guard let credential = library.credential else { return }
        let session = library.sessionID
        detailError = nil
        historyError = nil
        async let history = PullWebAPI.beanHistory(credential, id: summary.id)
        do {
            let result: WebBean
            if needsReadback {
                result = try await library.reloadBean(summary.id, session: session)
            } else {
                guard let bean = try await library.withCredential(session: session, {
                    try await PullWebAPI.bean($0, id: summary.id)
                }) else { throw PullWebError.status(404) }
                result = bean
            }
            guard !Task.isCancelled, session == library.sessionID else { return }
            detail = result
            if needsReadback {
                needsReadback = false
                changeError = nil
            }
        } catch {
            if !Task.isCancelled, session == library.sessionID { detailError = PullWebError.message(error) }
        }
        do {
            let result = try await history
            if !Task.isCancelled, session == library.sessionID {
                shots = result.brews
                historyNext = result.next
                moreError = nil
            }
        } catch {
            if !Task.isCancelled, session == library.sessionID { historyError = PullWebError.message(error) }
        }
    }
}

/// One group of the bean page's figures: "Espresso" or "Filter · Origami,
/// Today", then three equal columns of a small label over a big number with
/// its unit, in the shot page's hero style; a missing value reads "–".
private struct BeanFigureGroup: View {
    struct Figure {
        let label: String
        let value: String?
        let unit: String?
    }

    let title: String
    let context: String?
    let figures: [Figure]
    /// The shot page's 34 and 15 pt, growing with Dynamic Type so the
    /// numbers stay bigger than their labels; the row shrinks to fit.
    @ScaledMetric(relativeTo: .largeTitle) private var valueSize = 34
    @ScaledMetric(relativeTo: .subheadline) private var unitSize = 15

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 12) {
                ForEach(figures, id: \.label) { figure in
                    column(figure).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // On iPad the columns keep the phone's spacing instead of spreading out.
            .frame(maxWidth: 480, alignment: .leading)
        }
    }

    private var heading: Text {
        let word = Text(title).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
        guard let context, !context.isEmpty else { return word }
        return word + Text(" · \(context)").font(.footnote).foregroundStyle(Palette.dim)
    }

    private func column(_ figure: Figure) -> some View {
        let value = figure.value.flatMap { $0.isEmpty ? nil : $0 }
        return VStack(alignment: .leading, spacing: 3) {
            Text(figure.label).font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "–").font(.system(size: valueSize).monospacedDigit()).tracking(-0.7)
                    .foregroundStyle(value == nil ? Palette.dim : Palette.text)
                if value != nil, let unit = figure.unit {
                    Text(unit).font(.system(size: unitSize)).foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(figure.label)
        .accessibilityValue(value.map { figure.unit == "g" ? "\($0) grams" : $0 } ?? "none")
    }
}

private struct BeanDetailPhoto: View {
    let origin: URL
    let path: String
    let label: String
    var cutout = false
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if cutout {
                tile.aspectRatio(1, contentMode: .fit)
            } else {
                // A square tile, the photo filling it (Pull Web's gallery).
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { tile }
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
            }
        }
        .task(id: path) {
            let result = try? await PullWebAPI.thumbnail(origin: origin, path: path, cutout: cutout)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }

    @ViewBuilder private var tile: some View {
        if let image {
            Image(uiImage: image).resizable()
                .aspectRatio(contentMode: cutout ? .fit : .fill)
                .accessibilityLabel(label)
        } else {
            ZStack {
                Palette.track
                if failed {
                    Image(systemName: "photo").foregroundStyle(Palette.muted).accessibilityLabel("Photo unavailable")
                } else {
                    ProgressView().accessibilityLabel("Loading bag photo")
                }
            }
        }
    }
}

/// Full screen, one photo at a time: swipe sideways or use the arrows,
/// pinch or double-tap to zoom, swipe down to close. As in Photos, it
/// follows the appearance, and a tap hides the bars on black.
private struct BeanPhotoViewer: View {
    let origin: URL
    let photos: [WebBean.Artwork]
    let title: String
    @Binding var current: String
    @Environment(\.dismiss) private var dismiss
    @State private var immersive = false

    private var index: Int { photos.firstIndex { $0.id == current } ?? 0 }

    var body: some View {
        NavigationStack {
            TabView(selection: $current) {
                ForEach(photos) { photo in
                    LargeBeanPhoto(origin: origin, path: photo.url, label: "\(title) photo") {
                        withAnimation(.easeInOut(duration: 0.25)) { immersive.toggle() }
                    }
                    .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background((immersive ? Color.black : Palette.background).ignoresSafeArea())
            .toolbar(immersive ? .hidden : .visible, for: .navigationBar, .bottomBar)
            .statusBarHidden(immersive)
            .navigationTitle(photos.count > 1 ? "\(index + 1) of \(photos.count)" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                if photos.count > 1 {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Previous photo", systemImage: "chevron.backward") { step(-1) }
                            .disabled(index == 0)
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Spacer()
                        Button("Next photo", systemImage: "chevron.forward") { step(1) }
                            .disabled(index == photos.count - 1)
                            .keyboardShortcut(.rightArrow, modifiers: [])
                    }
                }
            }
        }
    }

    private func step(_ by: Int) {
        let next = min(max(index + by, 0), photos.count - 1)
        withAnimation { current = photos[next].id }
    }
}

private struct LargeBeanPhoto: View {
    let origin: URL
    let path: String
    let label: String
    let tap: () -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .scaleEffect(min(max(zoom * pinch, 1), 4))
                    .gesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in withAnimation(.snappy) { zoom = min(max(zoom * value.magnification, 1), 4) } })
                    .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2 } }
                    .onTapGesture(perform: tap)
                    .accessibilityLabel(label)
            } else if failed {
                Label("Photo unavailable", systemImage: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: path) {
            // The thumbnail first, then the large variant over it.
            if image == nil { image = try? await PullWebAPI.thumbnail(origin: origin, path: path, cutout: false) }
            let large = try? await PullWebAPI.largePhoto(origin: origin, path: path)
            guard !Task.isCancelled else { return }
            if let large { image = large }
            failed = image == nil
        }
    }
}

private enum BeanImageError: LocalizedError {
    case unreadable, unsupportedCutout, tooLarge

    var errorDescription: String? {
        switch self {
        case .unreadable: "This photo could not be read."
        case .unsupportedCutout: "Choose a PNG or WebP with a transparent background."
        case .tooLarge: "Choose a cutout smaller than 10 MB."
        }
    }
}

private enum BeanUploadImage {
    static func photo(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
              ] as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.88) else {
            throw BeanImageError.unreadable
        }
        return jpeg
    }

    static func cutout(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = 10 * 1024 * 1024
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw BeanImageError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let rawType = CGImageSourceGetType(source),
              let type = UTType(rawType as String), type == .png || type == .webP,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 384
              ] as CFDictionary),
              hasVisibleCutout(image) else {
            throw BeanImageError.unsupportedCutout
        }
        return data
    }

    private static func hasVisibleCutout(_ image: CGImage) -> Bool {
        let rowBytes = image.width * 4
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let data = context.data else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let alpha = stride(from: 3, to: rowBytes * image.height, by: 4)
        return alpha.contains { pixels[$0] < 255 } && alpha.contains { pixels[$0] > 0 }
    }
}

struct WebBeanEditor: View {
    let library: PullWebLibrary
    let bean: WebBean?
    let didSave: (WebBean) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var form: Draft
    @State private var saving = false
    @State private var error: String?
    private let session: UUID

    init(library: PullWebLibrary, bean: WebBean?, didSave: @escaping (WebBean) -> Void) {
        self.library = library
        self.bean = bean
        self.didSave = didSave
        session = library.sessionID
        _form = State(initialValue: Draft(bean))
    }

    var body: some View {
        NavigationStack {
            PullForm {
                if let error { Text(error).foregroundStyle(Palette.crema) }
                // Pull Web's form order: what it is, where it's from, the
                // recipe, the bag, then price, score and the owner's take.
                Section {
                    PullFieldRow(title: "Name", text: $form.name, prompt: "Required")
                    PullFieldRow(title: "Roaster", text: $form.roaster, prompt: "Optional")
                    FlavourTokenField(details: $form.details)
                } header: {
                    Text("Bean")
                } footer: {
                    Text("The roaster's tasting notes.")
                }
                Section {
                    PullFieldRow(title: "Country", text: $form.details.country, prompt: "Optional")
                    PullFieldRow(title: "Region", text: $form.details.region, prompt: "Optional")
                    PullFieldRow(title: "Farm", text: $form.details.farm, prompt: "Optional")
                    PullFieldRow(title: "Producer", text: $form.details.farmer, prompt: "Optional")
                    PullFieldRow(title: "Variety", text: $form.details.variety, prompt: "Optional")
                    PullFieldRow(title: "Process", text: $form.details.processing, prompt: "Optional")
                    PullFieldRow(title: "Elevation", text: $form.details.elevation, prompt: "Optional")
                    PullFieldRow(title: "Origin line", text: $form.details.originOwn,
                                 prompt: form.details.originPlaceholder.isEmpty ? "Optional" : form.details.originPlaceholder)
                } header: {
                    Text("Origin")
                } footer: {
                    Text("Sits under the name, on the hub too (about 26 characters fit). Left empty, it's country and process.")
                }
                Section("Recipe") {
                    PullFieldRow(title: "Dose", text: $form.dose, prompt: "Optional", unit: "g")
                        .keyboardType(.decimalPad)
                    PullFieldRow(title: "Target", text: $form.target, prompt: bean == nil ? "Default" : "Required", unit: "g")
                        .keyboardType(.numberPad)
                }
                Section("Bag") {
                    PullOptionalDayRow(title: "Roast date", day: $form.roastDate, unset: "Unknown")
                    PullFieldRow(title: "Bag size", text: $form.bag, prompt: "Optional", unit: "g")
                        .keyboardType(.numberPad)
                    Picker("Roast level", selection: $form.roastLevel) {
                        Text("Unspecified").tag("")
                        ForEach(["light", "medium", "dark"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Toggle("Custom rest window", isOn: $form.customRest)
                    if form.customRest {
                        PullFieldRow(title: "Rest from", text: $form.restFrom, prompt: "Days", unit: "days off roast")
                            .keyboardType(.numberPad)
                        PullFieldRow(title: "Rest to", text: $form.restTo, prompt: "Days", unit: "days off roast")
                            .keyboardType(.numberPad)
                    }
                    Picker("Roast type", selection: $form.details.roastingType) {
                        Text("Not set").tag("")
                        ForEach(WebBean.roastingTypes, id: \.value) { Text($0.label).tag($0.value) }
                    }
                    Toggle("Decaf", isOn: $form.details.decaffeinated)
                }
                Section {
                    PullOptionalDayRow(title: "Frozen", day: $form.frozenOn, unset: "Not frozen")
                    if !form.frozenOn.isEmpty {
                        PullOptionalDayRow(title: "Thawed", day: $form.thawedOn, unset: "Still frozen")
                    }
                } header: {
                    Text("Freezer")
                } footer: {
                    Text("Days in the freezer don't count towards the resting window. While a bag is still frozen it stays off the hub.")
                }
                .onChange(of: form.frozenOn) { _, from in if from.isEmpty { form.thawedOn = "" } }
                Section("Shop page") {
                    TextField("Shop page", text: $form.url, prompt: Text(verbatim: "https://"))
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Price and score") {
                    PullFieldRow(title: "Price", text: $form.details.price, prompt: "Optional", unit: "€")
                        .keyboardType(.decimalPad)
                    PullFieldRow(title: "Cup score", text: $form.details.cupScore, prompt: "Optional", unit: "points")
                        .keyboardType(.decimalPad)
                }
                Section("Tasting") {
                    // The shot editor's rating, in whole drops.
                    PullDropRatingRow(rating: $form.details.rating)
                    TextField("Note", text: $form.note, prompt: Text("Tasting notes, where it's from…"), axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(bean == nil ? "Add bean" : "Edit bean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView().accessibilityLabel("Saving bean") }
                    else { Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(form.name.trimmed.isEmpty || form == Draft(bean)) }
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() {
        let fields: [String: Any]
        do { fields = try form.fields(changedFrom: Draft(bean)) }
        catch { self.error = error.localizedDescription; return }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                let saved = try await library.saveBean(id: bean?.id, fields: fields, session: session)
                didSave(saved)
                dismiss()
            } catch is CancellationError {
                dismiss()
            } catch {
                self.error = PullWebError.message(error)
            }
        }
    }

    private struct Draft: Equatable {
        var name, roaster, dose, target, roastDate, bag, roastLevel, restFrom, restTo, url, note: String
        var frozenOn, thawedOn: String
        var customRest: Bool
        var details: WebBeanDetailsDraft

        init(_ bean: WebBean?) {
            name = bean?.name ?? ""
            details = WebBeanDetailsDraft(bean)
            roaster = bean?.roaster?.name ?? ""
            dose = bean?.doseDg.map(tenths) ?? ""
            target = bean?.targetG.map(String.init) ?? ""
            roastDate = bean?.roastDate ?? ""
            bag = bean?.bagG.map(String.init) ?? ""
            roastLevel = bean?.roastLevel ?? ""
            let window = bean?.restWindow
            customRest = window?.count == 2
            restFrom = window?.first.map(String.init) ?? ""
            restTo = window?.last.map(String.init) ?? ""
            url = bean?.url ?? ""
            note = bean?.note ?? ""
            frozenOn = bean?.freeze?.from ?? ""
            thawedOn = bean?.freeze?.until ?? ""
        }

        func fields(changedFrom previous: Self) throws -> [String: Any] {
            var fields = try details.fields(changedFrom: previous.details)
            fields["name"] = name.trimmed
            if roaster != previous.roaster { fields["roaster"] = roaster.trimmed }
            if dose != previous.dose { fields["dose_dg"] = try recipeTenths(dose, range: 10...400, label: "Dose") as Any? ?? NSNull() }
            if target != previous.target {
                guard let value = Int(target.trimmed), (1...255).contains(value) else {
                    throw RecipeInputError("Enter a whole target from 1 to 255 g.")
                }
                fields["target_g"] = value
            }
            if bag != previous.bag {
                if bag.trimmed.isEmpty { fields["bag_g"] = NSNull() }
                else if let size = Int(bag.trimmed), (0...5000).contains(size) { fields["bag_g"] = size }
                else { throw RecipeInputError("Enter a bag size from 0 to 5,000 g in whole grams.") }
            }
            if roastDate != previous.roastDate { fields["roast_date"] = roastDate.trimmed.isEmpty ? NSNull() : roastDate.trimmed as Any }
            if roastLevel != previous.roastLevel { fields["roast_level"] = roastLevel.isEmpty ? NSNull() : roastLevel as Any }
            if customRest != previous.customRest || (customRest && (restFrom != previous.restFrom || restTo != previous.restTo)) {
                if !customRest { fields["rest_window"] = NSNull() }
                else if let from = Int(restFrom.trimmed), let to = Int(restTo.trimmed), (0...365).contains(from), (from...365).contains(to) {
                    fields["rest_window"] = [from, to]
                } else { throw RecipeInputError("Enter an ordered rest window from 0 to 365 days.") }
            }
            if frozenOn != previous.frozenOn || thawedOn != previous.thawedOn {
                let from = frozenOn.trimmed, until = thawedOn.trimmed
                if from.isEmpty, !until.isEmpty { throw RecipeInputError("Enter the day the bag went into the freezer too.") }
                if from.isEmpty { fields["freeze"] = NSNull() }
                else {
                    guard let fromDay = WebBean.day(from) else { throw RecipeInputError("Enter Frozen as YYYY-MM-DD.") }
                    if until.isEmpty { fields["freeze"] = ["from": from, "until": NSNull()] }
                    else {
                        guard let untilDay = WebBean.day(until) else { throw RecipeInputError("Enter Thawed as YYYY-MM-DD.") }
                        guard untilDay >= fromDay else { throw RecipeInputError("Thawed can't be before Frozen.") }
                        fields["freeze"] = ["from": from, "until": until]
                    }
                }
            }
            if url != previous.url { fields["url"] = url.trimmed.isEmpty ? NSNull() : url.trimmed as Any }
            if note != previous.note { fields["note"] = note }
            return fields
        }
    }
}

/// The flavour profile as chips: a comma or return turns what's typed into
/// one, its × takes it away. What's still typed is saved too.
private struct FlavourTokenField: View {
    @Binding var details: WebBeanDetailsDraft
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                TextField("Flavour profile", text: Binding(
                    get: { details.pendingNote }, set: { details.typeNote($0) }
                ), prompt: Text(details.aromatics.isEmpty ? "Peach, jasmine" : "Add a note"))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.words)
                .submitLabel(.return)
                .focused($focused)
                .onSubmit {
                    let typed = !details.pendingNote.isEmpty
                    details.typeNote(details.pendingNote, submit: true)
                    if typed { focused = true }
                }
            } label: {
                Text("Flavour profile")
            }
            if !details.aromatics.isEmpty {
                PullFlavourChips(notes: details.aromatics) { details.removeNote($0) }
                    .padding(.bottom, 4)
            }
        }
    }
}

struct RecipeInputError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func recipeTenths(_ input: String, range: ClosedRange<Int>, label: String) throws -> Int? {
    guard !input.trimmed.isEmpty else { return nil }
    let normalized = input.trimmed.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
    let pieces = normalized.split(separator: ".", omittingEmptySubsequences: false)
    guard normalized.utf8.contains(where: { (48...57).contains($0) }),
          normalized.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
          pieces.count <= 2, pieces.dropFirst().allSatisfy({ $0.count <= 1 }),
          let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
          (Decimal(range.lowerBound)...Decimal(range.upperBound)).contains(value * 10) else {
        throw RecipeInputError("\(label) must be between \(tenths(range.lowerBound)) and \(tenths(range.upperBound)), with at most one decimal place.")
    }
    return NSDecimalNumber(decimal: value * 10).intValue
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
#endif

#if os(iOS)
/// "New bag" (Pull Web's rebuy, `pull-ui/src/app/beans/bean_id.rs`): a copy
/// of this coffee, photos and hub image too, with the roast date picked here.
/// Quick days set the date; "Not known yet" leaves it empty. The old bag
/// stays open, since sometimes both are; finish it separately.
struct WebNewBagSheet: View {
    let library: PullWebLibrary
    let bean: WebBean
    let added: (WebBean) -> Void
    @Environment(\.dismiss) private var dismiss
    /// nil: not known yet.
    @State private var roasted: Date? = Calendar.current.startOfDay(for: .now)
    @State private var saving = false
    @State private var error: String?

    private enum Quick: Hashable { case daysAgo(Int), unknown }
    private static let quick: [(label: String, value: Quick)] = [
        ("Today", .daysAgo(0)), ("Yesterday", .daysAgo(1)), ("2 days ago", .daysAgo(2)), ("Not known yet", .unknown),
    ]

    var body: some View {
        NavigationStack {
            PullForm {
                Section {
                    DatePicker("Roasted", selection: Binding(
                        get: { roasted ?? today },
                        set: { roasted = Calendar.current.startOfDay(for: $0) }
                    ), in: ...Date.now, displayedComponents: .date)
                    .foregroundStyle(roasted == nil ? Palette.muted : Palette.text)
                    quickDays
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let rest = restPreview { Text(rest) }
                        Text("Copies the name, roaster, recipe, bag details, photos and hub image, but not the rating.")
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Palette.muted) }
                }
            }
            .navigationTitle("New bag of \(bean.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Add bag", systemImage: "checkmark", action: save) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(saving)
    }

    private var quickDays: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(Self.quick, id: \.value) { quick in
                let pressed = isSelected(quick.value)
                Button(quick.label) { select(quick.value) }
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .foregroundStyle(pressed ? Palette.background : Palette.text)
                    .background(pressed ? Palette.text : Palette.line.opacity(0.6), in: Capsule())
                    .contentShape(Capsule())
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityAddTraits(pressed ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick dates")
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private func day(_ back: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -back, to: today) ?? today
    }

    private func isSelected(_ quick: Quick) -> Bool {
        switch quick {
        case .unknown: roasted == nil
        case .daysAgo(let n): roasted.map { Calendar.current.isDate($0, inSameDayAs: day(n)) } ?? false
        }
    }

    private func select(_ quick: Quick) {
        switch quick {
        case .unknown: roasted = nil
        case .daysAgo(let n): roasted = day(n)
        }
    }

    /// What the date means for resting, as Pull Web says it:
    /// "Resting, ready from 16 Dec · best until 23 Dec".
    private var restPreview: String? {
        guard let window = bean.restDays, window.count == 2 else { return nil }
        guard let roasted else { return "No roast date yet: the resting count starts once you add it." }
        let calendar = Calendar.current
        let ready = calendar.date(byAdding: .day, value: window[0], to: roasted) ?? roasted
        let until = calendar.date(byAdding: .day, value: window[1], to: roasted) ?? roasted
        let short = { (date: Date) in date.formatted(.dateTime.day().month(.abbreviated)) }
        if today < ready { return "Resting, ready from \(short(ready)) · best until \(short(until))" }
        if today <= until { return "In its window, best until \(short(until))" }
        return "Past its best since \(short(calendar.date(byAdding: .day, value: 1, to: until) ?? until))"
    }

    private func save() {
        let date = roasted.map { date -> String in
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let session = library.sessionID
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                let bean = try await library.rebuyBean(bean.id, roastDate: date, session: session)
                dismiss()
                added(bean)
            } catch {
                if session == library.sessionID { self.error = PullWebError.message(error) }
            }
        }
    }
}

/// A quick action's "Frozen" / "Thawed", in the New bag toast's capsule.
private struct DoneToast: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark")
            .font(.subheadline)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassEffect(.regular, in: Capsule())
            .padding(.bottom, 12)
            .accessibilityHidden(true)
    }
}

/// "New bag added · Undo" on the new bag's page, as on Pull Web.
private struct NewBagToast: View {
    let undo: () -> Void
    let busy: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text("New bag added")
            if busy { ProgressView() } else {
                Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
                    .pullGlassButton()
            }
        }
        .font(.subheadline)
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
    }
}
#endif
