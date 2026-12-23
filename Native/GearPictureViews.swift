#if os(iOS)
import SwiftUI
import UIKit

// The drawings of brewers, machines, prep tools, grinders and kettles on the
// iPhone and iPad (GearPictures.swift): in the settings lists, by the title
// of each one's page, and at the top of its add and edit forms, where the
// drawing opens a page of tiles to pick from.

extension GearPictureArt {
    @MainActor private static var known: [String: Bool] = [:]

    /// Whether the catalogue has art under this name (asked once per name).
    @MainActor static func has(_ asset: String) -> Bool {
        if let hit = known[asset] { return hit }
        let hit = UIImage(named: asset) != nil
        known[asset] = hit
        return hit
    }

    @MainActor static func asset(_ shown: String?, kind: GearPictureKind) -> String? {
        asset(shown, kind: kind, has: has)
    }
}

/// A drawing, decorative: the row or title next to it says what it is.
/// Nothing when there is nothing to draw (an older server).
struct GearPictureImage: View {
    let shown: String?
    let kind: GearPictureKind
    let size: CGFloat
    var dimmed = false

    var body: some View {
        if let asset = GearPictureArt.asset(shown, kind: kind) {
            Image(decorative: asset)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .opacity(dimmed ? 0.45 : 1)
                .accessibilityHidden(true)
        }
    }
}

/// A settings row with the drawing on its left, 46 pt (growing a little with
/// Dynamic Type); archived ones dimmed. Without a drawing, the row as before.
struct GearPictureRow<Content: View>: View {
    let shown: String?
    let kind: GearPictureKind
    var archived = false
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 46

    var body: some View {
        if shown == nil {
            content
        } else {
            HStack(spacing: 12) {
                GearPictureImage(shown: shown, kind: kind, size: min(size, 64), dimmed: archived)
                content
            }
        }
    }
}

/// The top of a page that only shows the thing (the kettle page): the drawing, 88 pt,
/// by its name, as the bean page's header. Nothing without a drawing.
struct GearPictureHeader: View {
    let shown: String?
    let kind: GearPictureKind
    let title: String
    let subtitle: String?
    var archived = false

    var body: some View {
        if shown != nil {
            Section {
                HStack(spacing: 16) {
                    GearPictureImage(shown: shown, kind: kind, size: 88, dimmed: archived)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title2.weight(.semibold)).foregroundStyle(Palette.text)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
        }
    }
}

/// The top of an add or edit form: the drawing, 88 pt, by the name ("New
/// grinder" on Add). The drawing is a button with a pencil that opens the
/// tiles; without the list of drawings it is only shown. A page that only
/// shows the thing uses GearPictureHeader (no pencil).
struct GearPictureEditHeader: View {
    let draft: GearPictureDraft
    /// Nil until the drawings are read (or when that fails): no pencil.
    let list: GearPictureList?
    let title: String
    var subtitle: String?
    var archived = false
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 16))
            layout {
                drawing
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).foregroundStyle(Palette.muted)
                    }
                }
                .accessibilityElement(children: .combine)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
    }

    @ViewBuilder private var drawing: some View {
        let image = GearPictureImage(shown: draft.shown, kind: draft.kind, size: 88, dimmed: archived)
        if list != nil {
            Button(action: choose) {
                image
                    .padding(4)
                    .overlay(alignment: .bottomTrailing) { GearPicturePencil().accessibilityHidden(true) }
                    .contentShape(.rect(cornerRadius: 16, style: .continuous))
                    .accessibilityElement(children: .ignore)
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel("Picture")
            .accessibilityValue(draft.spoken(list))
            .accessibilityHint("Changes the picture.")
            .accessibilityIdentifier("gear-picture")
        } else {
            image.padding(4)
        }
    }
}

/// The small round pencil at the drawing's bottom right.
private struct GearPicturePencil: View {
    var body: some View {
        Image(systemName: "pencil")
            .accessibilityHidden(true)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.muted)
            .frame(width: 28, height: 28)
            .background(Palette.card, in: .circle)
            .overlay { Circle().strokeBorder(Palette.cardBorder, lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

extension View {
    /// An add form's title: with the drawing at the top, its header says
    /// "New grinder", so the bar shows no title (it is still the screen's
    /// name for VoiceOver and the window).
    @ViewBuilder func gearFormTitle(_ title: String, hidden: Bool) -> some View {
        if hidden {
            navigationTitle(title).toolbar(removing: .title)
        } else {
            navigationTitle(title)
        }
    }

    /// An add or edit form's drawing: follows what's typed while Automatic
    /// (GET /pictures/match, 300 ms after the last change; a newer change
    /// cancels the older request, and a failure keeps the last drawing), and
    /// opens the tiles. `query`: GearPictureMatch.query for the form's fields;
    /// nil asks nothing (an older server).
    func gearPictureForm(draft: Binding<GearPictureDraft>, list: GearPictureList?, choosing: Binding<Bool>,
                         credential: PullWebCredential?, query: String?) -> some View {
        modifier(GearPictureFormModifier(draft: draft, list: list, choosing: choosing,
                                         credential: credential, query: query))
    }
}

private struct GearPictureFormModifier: ViewModifier {
    @Binding var draft: GearPictureDraft
    let list: GearPictureList?
    @Binding var choosing: Bool
    let credential: PullWebCredential?
    let query: String?

    func body(content: Content) -> some View {
        content
            .task(id: query) {
                guard let query, let credential else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                let answer = try? await PullWebAPI.pictureMatch(credential, query: query)
                // A late answer for older text is dropped: its task was cancelled.
                guard !Task.isCancelled else { return }
                draft.apply(answer)
            }
            .navigationDestination(isPresented: $choosing) {
                if let list { GearPicturePicker(draft: $draft, list: list) }
            }
    }
}

/// A page of tiles, Automatic first, the picked one outlined in crema. A tap
/// picks and goes back; the form saves it with the rest.
struct GearPicturePicker: View {
    @Binding var draft: GearPictureDraft
    let list: GearPictureList
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 104

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 10)], spacing: 10) {
                tile(nil, title: "Automatic", drawing: draft.automatic, detail: draft.automaticLabel(list))
                ForEach(list.of(draft.kind)) { picture in
                    tile(picture.key, title: picture.label, drawing: picture.key, detail: nil)
                }
            }
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .navigationTitle("Picture")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tile(_ key: String?, title: String, drawing: String, detail: String?) -> some View {
        let on = draft.picked == key
        return Button {
            draft.picked = key
            dismiss()
        } label: {
            VStack(spacing: 6) {
                GearPictureImage(shown: drawing, kind: draft.kind, size: 64)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity)
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(Palette.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
            .background(Palette.card, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(on ? Palette.crema : Palette.cardBorder, lineWidth: on ? 2 : 1)
            }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(detail.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
#endif
