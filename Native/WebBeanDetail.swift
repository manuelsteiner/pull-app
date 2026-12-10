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
            case .archive(true): "This bean leaves the Ready carousel. Its shots stay in your history."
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
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 18) {
                    if let origin = library.credential?.origin {
                        PullCarouselArtwork(bean: bean, origin: origin, size: 96)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(bean.name).font(.largeTitle.weight(.medium)).accessibilityAddTraits(.isHeader)
                        if !bean.subtitle.isEmpty { Text(bean.subtitle).foregroundStyle(Palette.muted) }
                    }
                }
                if let detailError {
                    Text(detailError).foregroundStyle(Palette.muted)
                    Button("Retry") { reload += 1 }
                } else if detail == nil {
                    ProgressView("Loading bean…")
                }
                if bean.doseDg != nil || bean.targetG != nil || bean.lastGrind?.isEmpty == false {
                    GroupBox("Recipe") {
                        VStack(spacing: 10) {
                            if let dose = bean.doseDg { LabeledContent("Dose", value: "\(tenths(dose)) g") }
                            if let target = bean.targetG { LabeledContent("Target", value: "\(target) g") }
                            if let grind = bean.lastGrind, !grind.isEmpty { LabeledContent("Last grind", value: grind) }
                        }
                        .monospacedDigit()
                    }
                }
                if bean.roastLevel != nil || bean.roastDate != nil || bean.bagG != nil ||
                    bean.restDays?.count == 2 || bean.shotsLeft != nil || bean.freeze != nil {
                    GroupBox("Bag") {
                        VStack(spacing: 10) {
                            if let level = bean.roastLevel { LabeledContent("Roast", value: level.capitalized) }
                            if let roasted = bean.roastDate { LabeledContent("Roasted", value: roasted) }
                            if let frozen = frozenLabel(bean) { LabeledContent("Frozen", value: frozen) }
                            if let rest = bean.restDays, rest.count == 2 {
                                LabeledContent("Rest window", value: "\(rest[0])–\(rest[1]) days")
                            }
                            if let bag = bean.bagG { LabeledContent("Bag size", value: "\(bag) g") }
                            if let left = bean.shotsLeft { LabeledContent("Estimated shots left", value: String(left)) }
                        }
                    }
                }
                if let note = bean.note, !note.isEmpty { Text(note) }
                if let raw = bean.url, let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
                    Link("Shop page", destination: url)
                }
                if let origin = library.credential?.origin, detail != nil {
                    media(bean, origin: origin)
                    if let working { ProgressView(working) }
                    if let changeError {
                        Text(changeError).foregroundStyle(Palette.muted)
                        if needsReadback { Button("Refresh bean") { reload += 1 } }
                    }
                    HStack(spacing: 10) {
                        Button("New bag", systemImage: "arrow.triangle.2.circlepath") { buyingNewBag = true }
                            .pullGlassButton()
                            .disabled(!canChange)
                        Button(bean.archivedAt == nil ? "Archive bean" : "Unarchive bean",
                               systemImage: bean.archivedAt == nil ? "archivebox" : "arrow.up.bin") {
                            confirming = .archive(bean.archivedAt == nil)
                        }
                        .pullGlassButton()
                        .disabled(!canChange)
                    }
                }
                Divider()
                shotHistory
            }
            .groupBoxStyle(BeanDetailSectionStyle())
            .padding(22)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail != nil {
                Button("Edit", systemImage: "pencil") { editing = true }
                    .disabled(!canChange)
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
        .navigationDestination(item: $newBagID) { _ in
            if let newBag { WebBeanDetail(library: library, summary: newBag, addedFrom: summary.id) }
        }
        .overlay(alignment: .bottom) {
            if addedFrom != nil, showsAdded {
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

    private func media(_ bean: WebBean, origin: URL) -> some View {
        GroupBox("Photos") {
            VStack(alignment: .leading, spacing: 12) {
                if let photos = bean.photos, !photos.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(photos) { photo in
                                let isCover = photo.recordID.map { $0 == bean.cover?.recordID } ?? false
                                VStack(spacing: 4) {
                                    BeanDetailPhoto(origin: origin, path: photo.url, label: isCover ? "Cover photo" : "Bean photo")
                                    if let id = photo.recordID {
                                        Menu {
                                            if !isCover {
                                                Button("Set as cover") {
                                                    perform("Setting cover…") {
                                                        try await PullWebAPI.makeBeanCover($0, beanID: bean.id, photoID: id)
                                                        return nil
                                                    }
                                                }
                                            }
                                            Button("Remove photo", role: .destructive) { confirming = .removePhoto(id) }
                                        } label: {
                                            Label(isCover ? "Cover" : "Photo options", systemImage: "ellipsis.circle")
                                                .font(.footnote)
                                        }
                                        .disabled(!canChange)
                                    }
                                }
                            }
                        }
                    }
                }
                PhotosPicker(selection: $photoItem, matching: .images, preferredItemEncoding: .current) {
                    Label("Add photo", systemImage: "photo.badge.plus")
                }
                .disabled(!canChange)
                if let cutout = bean.cutout {
                    BeanDetailPhoto(origin: origin, path: cutout.url, label: "Bag cutout", cutout: true)
                    Button("Remove cutout") { confirming = .removeCutout }
                        .disabled(!canChange)
                }
                Button(bean.cutout == nil ? "Add cutout" : "Replace cutout") { importingCutout = true }
                    .disabled(!canChange)
                Text("Choose a transparent PNG or WebP for the cutout.")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent shots").font(.headline).accessibilityAddTraits(.isHeader)
            if let historyError {
                Text(historyError).foregroundStyle(Palette.muted)
                Button("Retry history") { reload += 1 }
            } else if let shots {
                let visible = library.restoredShots.values.filter { $0.bean?.id == summary.id }
                    .reduce(shots.filter { !library.deletedShotIDs.contains($0.id) }) {
                        library.recentShots($0, inserting: $1, limit: 30)
                    }
                WebShotUndo(library: library, beanID: summary.id)
                if visible.isEmpty { Text("No shots for this bean yet.").foregroundStyle(Palette.muted) }
                ForEach(visible) { shot in
                    NavigationLink {
                        WebShotDetail(library: library, summary: shot)
                    } label: {
                        HStack {
                            Text(library.shotDate(shot.date))
                            Spacer()
                            if let duration = shot.durationDs { Text("\(tenths(duration)) s") }
                            if let yield = shot.yieldDg { Text("\(tenths(yield)) g") }
                            Image(systemName: "chevron.forward").font(.caption).accessibilityHidden(true)
                        }
                        .font(.subheadline.monospacedDigit())
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ProgressView("Loading shots…")
            }
        }
    }

    private func load() async {
        guard let credential = library.credential else { return }
        let session = library.sessionID
        detailError = nil
        historyError = nil
        async let history = PullWebAPI.beanShots(credential, id: summary.id)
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
            if !Task.isCancelled, session == library.sessionID { shots = result }
        } catch {
            if !Task.isCancelled, session == library.sessionID { historyError = PullWebError.message(error) }
        }
    }
}

private struct BeanDetailSectionStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(Palette.line).frame(height: 1).accessibilityHidden(true)
            configuration.label
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            configuration.content
        }
        .foregroundStyle(Palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            if let image {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(label)
            } else if failed {
                Label("Photo unavailable", systemImage: "photo").font(.caption)
            } else {
                ProgressView().accessibilityLabel("Loading bag photo")
            }
        }
        .frame(width: 132, height: 132)
        .task(id: path) {
            let result = try? await PullWebAPI.thumbnail(origin: origin, path: path, cutout: cutout)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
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
            Form {
                if let error { Text(error).foregroundStyle(Palette.crema) }
                Section("Bean") {
                    TextField("Name", text: $form.name)
                    TextField("Origin", text: $form.origin)
                    TextField("Roaster", text: $form.roaster)
                }
                Section("Recipe") {
                    TextField("Dose (g)", text: $form.dose).keyboardType(.decimalPad)
                    LabeledContent("Target (g)") {
                        TextField(bean == nil ? "Use default" : "Target", text: $form.target)
                            .keyboardType(.numberPad).accessibilityLabel("Target (g)")
                    }
                }
                Section("Bag") {
                    TextField("Roast date (YYYY-MM-DD)", text: $form.roastDate)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Bag size (g)", text: $form.bag).keyboardType(.numberPad)
                    Picker("Roast level", selection: $form.roastLevel) {
                        Text("Unspecified").tag("")
                        ForEach(["light", "medium", "dark"], id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Toggle("Custom rest window", isOn: $form.customRest)
                    if form.customRest {
                        TextField("Rest from (days)", text: $form.restFrom).keyboardType(.numberPad)
                        TextField("Rest to (days)", text: $form.restTo).keyboardType(.numberPad)
                    }
                }
                Section {
                    TextField("Frozen (YYYY-MM-DD)", text: $form.frozenOn)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("Thawed (YYYY-MM-DD)", text: $form.thawedOn)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                } header: {
                    Text("Freezer")
                } footer: {
                    Text("Days in the freezer don't count towards the resting window. Leave Thawed empty while the bag is still frozen: it stays off the hub until then.")
                }
                Section("Notes") {
                    TextField("Shop page", text: $form.url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Note", text: $form.note, axis: .vertical).lineLimit(3...8)
                }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(Palette.background)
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
        var name, origin, roaster, dose, target, roastDate, bag, roastLevel, restFrom, restTo, url, note: String
        var frozenOn, thawedOn: String
        var customRest: Bool

        init(_ bean: WebBean?) {
            name = bean?.name ?? ""
            origin = bean?.origin ?? ""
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
            var fields: [String: Any] = ["name": name.trimmed]
            if origin != previous.origin { fields["origin"] = origin.trimmed }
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
            Form {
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
                        Text("Copies the name, roaster, recipe, photos and hub image.")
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
