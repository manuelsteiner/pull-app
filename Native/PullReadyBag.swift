import SwiftUI

/// The bag over the big number on the ready screens, shared by Pull and
/// Brew (design/README.md "Ready bag"): while the carousel moves, each
/// bean shows its bag's art; once it settles (`PullReadyBagTiming.hold`),
/// the bag morphs into the numbers. A tap on the bag shows the numbers at
/// once. The screens own the inputs (which bean, whether the carousel is
/// paging); this owns what is shown and when it fades.
struct PullReadyBagVisit: Equatable {
    let device: PullWebCredential
    let beanID: String
}

@MainActor
@Observable
final class PullReadyBag {
    struct Bag {
        let visit: PullReadyBagVisit
        let key: BeanArtworkKey
        let image: UIImage
        var fadeID: UUID?
    }

    struct Presentation: Equatable {
        let entry: PullReadyBagVisit?
        let dragging: Bool
    }

    /// What the screen reads now: the entry (nil without art for it), the
    /// bean on screen and whether the carousel is paging.
    struct Inputs {
        let entry: PullReadyBagVisit?
        let bean: WebBean?
        let paging: Bool
    }

    #if DEBUG
    /// Screenshots: the carousel held mid-swipe (BrewScreenSnapshot `bag`).
    static var debugPaging = false
    #endif

    private(set) var shown: Bag?
    private(set) var skipped: PullReadyBagVisit?
    #if os(iOS)
    /// The page's settle after a swipe ends (`PullReadyBagTiming.pageAnimation`).
    var dragSettling: UUID?
    #endif

    /// The entry for a bean, only while the screen is up, awake and moves.
    static func visit(for bean: WebBean?, credential: PullWebCredential?, active: Bool) -> PullReadyBagVisit? {
        guard active, let bean, let credential else { return nil }
        return PullReadyBagVisit(device: credential, beanID: bean.id)
    }

    /// Whether the carousel counts as moving: a swipe on the watch; a swipe
    /// and its page settling on the iPhone and iPad.
    func paging(dragging: Bool) -> Bool {
        #if DEBUG
        if Self.debugPaging { return true }
        #endif
        #if os(watchOS)
        return dragging
        #else
        return dragging || dragSettling != nil
        #endif
    }

    func cached(_ entry: PullReadyBagVisit?, bean: WebBean?) -> Bag? {
        guard let entry, skipped != entry,
              let key = BeanArtworkKey(bean: bean, origin: entry.device.origin),
              let image = PullWebAPI.cachedThumbnail(origin: key.origin, path: key.path, cutout: key.cutout) else {
            return nil
        }
        return Bag(visit: entry, key: key, image: image)
    }

    /// The bag over a bean's number: `entry` is that bean's, `current` the
    /// bean on screen's.
    func artwork(for bean: WebBean?, entry: PullReadyBagVisit?, current: PullReadyBagVisit?, paging: Bool) -> Bag? {
        if paging, let bag = cached(entry, bean: bean) { return bag }
        guard let shown, shown.visit == current, bean?.id == shown.visit.beanID,
              BeanArtworkKey(bean: bean, origin: current?.device.origin) == shown.key else { return nil }
        return shown
    }

    /// A pick in the carousel: the new bean's bag at once, from the cache.
    func select(_ entry: PullReadyBagVisit?, bean: WebBean?) {
        skipped = nil
        shown = cached(entry, bean: bean)
    }

    /// A tap on the bag: the numbers now, and the bag stays away this visit.
    func skip(_ bag: Bag) {
        skipped = bag.visit
        fade(bag.visit)
    }

    /// A tap on the numbers: they stay this visit.
    func markSkipped(_ entry: PullReadyBagVisit?) {
        skipped = entry
    }

    /// The numbers stay this visit and the bag goes (a mode change).
    func hide(skipping entry: PullReadyBagVisit?) {
        skipped = entry
        shown = nil
    }

    func reset() {
        shown = nil
        skipped = nil
        #if os(iOS)
        dragSettling = nil
        #endif
    }

    func present(_ presentation: Presentation, inputs: @MainActor () -> Inputs) async {
        guard !Task.isCancelled else { return }
        guard let entry = presentation.entry,
              let key = BeanArtworkKey(bean: inputs().bean, origin: entry.device.origin) else {
            shown = nil
            skipped = nil
            return
        }
        if skipped != entry { skipped = nil }
        if shown?.visit != entry {
            let now = inputs()
            shown = cached(now.entry, bean: now.bean)
        }
        ReadyBeanArtwork.shared.prioritize(key)
        do {
            if shown == nil {
                let bag: Bag? = try await PullReadyBagTiming.waitForArtwork {
                    let now = inputs()
                    guard now.entry == entry else { return nil }
                    return cached(now.entry, bean: now.bean)
                }
                guard inputs().entry == entry, skipped != entry else { return }
                shown = bag
            }
            guard !presentation.dragging, shown?.visit == entry else { return }
            try await PullReadyBagTiming.waitForQuiet()
            let now = inputs()
            guard now.entry == entry, !now.paging else { return }
            fade(entry)
        } catch { return }
    }

    private func fade(_ entry: PullReadyBagVisit) {
        guard shown?.visit == entry, shown?.fadeID == nil else { return }
        withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4)) {
            shown?.fadeID = UUID()
        }
    }

    /// After the morph, the bag leaves.
    func finishFade(_ fadeID: UUID?) async {
        guard let fadeID else { return }
        do { try await Task.sleep(for: PullReadyBagTiming.morph) } catch { return }
        if shown?.fadeID == fadeID { shown = nil }
    }

    /// The bags to load: the beans near the one on screen first, then the rest.
    static func preload(_ beans: [WebBean], index: Int, origin: URL?) {
        guard let origin else { return }
        let roster = beans.compactMap { BeanArtworkKey(bean: $0, origin: origin) }
        guard !roster.isEmpty else { return }
        let priority = [index, index + 1, index - 1, index + 2, index - 2].compactMap { position -> BeanArtworkKey? in
            guard beans.indices.contains(position) else { return nil }
            return BeanArtworkKey(bean: beans[position], origin: origin)
        }
        ReadyBeanArtwork.shared.preload(priority + roster.filter { !priority.contains($0) })
    }
}

extension View {
    /// The ready screen's bag timing: present on each bean and swipe,
    /// settle the page after a swipe (iPhone, iPad), leave after the morph.
    func pullReadyBag(_ model: PullReadyBag, entry: PullReadyBagVisit?, dragging: Bool,
                      inputs: @escaping @MainActor () -> PullReadyBag.Inputs) -> some View {
        let paging = model.paging(dragging: dragging)
        return self
            .task(id: PullReadyBag.Presentation(entry: entry, dragging: paging)) {
                await model.present(PullReadyBag.Presentation(entry: entry, dragging: paging), inputs: inputs)
            }
            #if os(iOS)
            .onChange(of: dragging) { _, active in
                model.dragSettling = active ? nil : UUID()
            }
            .task(id: model.dragSettling) {
                guard let settling = model.dragSettling else { return }
                do { try await Task.sleep(for: PullReadyBagTiming.pageAnimation) } catch { return }
                if model.dragSettling == settling { model.dragSettling = nil }
            }
            #endif
            .task(id: model.shown?.fadeID) { await model.finishFade(model.shown?.fadeID) }
    }
}
