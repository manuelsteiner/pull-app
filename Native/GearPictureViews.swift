#if os(iOS)
import SwiftUI
import UIKit

// The drawings of brewers, machines and prep tools on the iPhone and iPad
// (GearPictures.swift): in the settings lists, by the title of each one's
// page, and the Picture field of its form with a page of tiles to pick from.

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

/// The top of a brewer's, machine's or prep tool's page: the drawing, 88 pt,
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

/// What a form's Picture field works with: the choices, what was saved, and
/// what the server draws for it now.
struct GearPictureChoice {
    let kind: GearPictureKind
    let list: GearPictureList
    /// The saved choice (nil: automatic); nil for a new record too.
    let saved: String?
    /// The saved record's `picture_shown`; nil for a new record.
    let shown: String?

    /// While Automatic is picked: the server's match when the record is saved
    /// as automatic, else the kind's plain drawing (the match comes with the save).
    var automatic: String { saved == nil ? (shown ?? kind.plain) : kind.plain }
    /// The matched drawing's name, when the server's match is known.
    var automaticLabel: String? { saved == nil ? list.label(shown, kind: kind) : nil }

    func label(_ key: String) -> String { list.label(key, kind: kind) ?? key }
}

/// The form's Picture row: the drawing and "Automatic" (the match dimmer) or
/// the picked drawing's name. It opens the tiles.
struct GearPictureField: View {
    let choice: GearPictureChoice
    @Binding var picked: String?
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 36

    var body: some View {
        NavigationLink {
            GearPicturePicker(choice: choice, picked: $picked)
        } label: {
            LabeledContent {
                HStack(spacing: 10) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(picked.map(choice.label) ?? "Automatic").foregroundStyle(Palette.text)
                        if picked == nil, let match = choice.automaticLabel {
                            Text(match).font(.footnote).foregroundStyle(Palette.dim)
                        }
                    }
                    .multilineTextAlignment(.trailing)
                    GearPictureImage(shown: picked ?? choice.automatic, kind: choice.kind, size: min(size, 52))
                }
            } label: {
                Text("Picture")
            }
        }
        .accessibilityValue(picked.map(choice.label) ?? ["Automatic", choice.automaticLabel].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A page of tiles, Automatic first, the picked one outlined in crema. A tap
/// picks and goes back; the form saves it with the rest.
struct GearPicturePicker: View {
    let choice: GearPictureChoice
    @Binding var picked: String?
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 104

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 10)], spacing: 10) {
                tile(nil, title: "Automatic", drawing: choice.automatic, detail: choice.automaticLabel)
                ForEach(choice.list.of(choice.kind)) { picture in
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
        let on = picked == key
        return Button {
            picked = key
            dismiss()
        } label: {
            VStack(spacing: 6) {
                GearPictureImage(shown: drawing, kind: choice.kind, size: 64)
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
