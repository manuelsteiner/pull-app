#if os(iOS) && DEBUG
import SwiftUI

/// The Beans list's rows (grams over a fill bar, amber when nearly empty)
/// for a new bag, a started bag, a nearly empty one (38 of 500 g), a full
/// 1000 g bag, a finished bag (12
/// shots · 3 brews) and one that made nothing, a bag
/// with filter brews only (not new), one without a bag size (no grams), bags
/// with a tall (81 × 112), square and wide cutout, which stand on the row
/// and must stay whole in their box, and one with a cover photo, in
/// and two with a long roaster · origin and resting line, which must stay one
/// line each, cut with an ellipsis, in
/// light and dark: the Xcode previews below, and on a simulator with the
/// launch argument `-PullBeanRowSnapshot` (light) or `-PullBeanRowSnapshotDark`
/// (for screenshots without a server).
struct WebBeanRowSnapshot: View {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }
    static var requested: Bool { arguments.contains("-PullBeanRowSnapshot") || arguments.contains("-PullBeanRowSnapshotDark") }

    var body: some View {
        let dark = Self.arguments.contains("-PullBeanRowSnapshotDark")
        WebBeanRowSamples()
            .environment(\.colorScheme, dark ? .dark : .light)
            .background((dark ? Color.black : Color.white).ignoresSafeArea())
    }
}

private struct WebBeanRowSamples: View {
    var body: some View {
        List {
            Section {
                ForEach(Self.beans) { bean in
                    WebBeanRow(bean: bean) {
                        let art = Self.art[bean.id]
                        WebBeanArtFrame(image: art?.image, cutout: art?.cutout ?? false, size: 52)
                    }
                        .listRowBackground(Palette.card)
                }
            }
        }
        .pullList()
    }

    static let beans: [WebBean] = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Days before today as "YYYY-MM-DD", so the resting lines hold.
        func ago(_ days: Int) -> String {
            let date = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let json = """
        [{"id": "longlines000001", "name": "El Paraíso Lychee Double Anaerobic", "origin": "Colombia, Fermentation",
          "roaster": {"name": "SQR Coffee"}, "target_g": 36, "shots": 4, "last_pulled_at": 1795150000, "grams_left": 163, "bag_g": 250,
          "roast_date": "\(ago(10))", "rest_days": [7, 23], "freeze": {"from": "\(ago(8))", "until": "\(ago(6))"}},
         {"id": "longlines000002", "name": "Finca Deborah", "origin": "Panama, Volcán, Gesha, washed, carbonic maceration",
          "roaster": {"name": "Very Long Roastery Name"}, "target_g": 36, "shots": 0, "brews": 0, "grams_left": 1000, "bag_g": 1000,
          "roast_date": "\(ago(2))", "rest_days": [21, 60], "decaffeinated": true},
         {"id": "newbag000000001", "name": "Hartume", "origin": "Ethiopia, natural", "roaster": {"name": "Example Roasters"},
          "target_g": 40, "shots": 0, "brews": 0, "grams_left": 250, "bag_g": 250, "archived_at": null},
         {"id": "started00000001", "name": "La Palma", "origin": "Colombia, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 5, "last_pulled_at": 1795150000, "grams_left": 163.6, "bag_g": 500},
         {"id": "nearlyempty0001", "name": "Kochere", "origin": "Ethiopia, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 22, "last_pulled_at": 1795150000, "grams_left": 38, "bag_g": 500},
         {"id": "finished0000001", "name": "Kiamabara", "origin": "Kenya, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 38, "shots": 12, "brews": 3, "archived_at": 1795150000, "grams_left": 40, "bag_g": 250},
         {"id": "finished0000002", "name": "Nothing Made", "origin": "Kenya, natural", "roaster": {"name": "Example Roasters"},
          "shots": 0, "brews": 0, "archived_at": 1795150000},
         {"id": "tallcutout00001", "name": "Gesha Village Lot 74 Extra Long Name", "origin": "Ethiopia, washed",
          "roaster": {"name": "Example Roasters"}, "target_g": 36, "shots": 0, "brews": 2, "grams_left": 620, "bag_g": 1000,
          "cutout": {"id": "c4aaaaaaaaaaaaa", "url": "/files/c4aaaaaaaaaaaaa"}},
         {"id": "squarecutout001", "name": "Huila Decaf", "origin": "Colombia, sugarcane", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 3, "last_pulled_at": 1795150000, "grams_left": 52, "bag_g": 250,
          "cutout": {"id": "c5aaaaaaaaaaaaa", "url": "/files/c5aaaaaaaaaaaaa"}},
         {"id": "widecutout00001", "name": "Tin of Sumatra", "origin": "Indonesia, wet hulled", "roaster": {"name": "Example Roasters"},
          "target_g": 38, "shots": 8, "last_pulled_at": 1795150000,
          "cutout": {"id": "c6aaaaaaaaaaaaa", "url": "/files/c6aaaaaaaaaaaaa"}},
         {"id": "coverphoto00001", "name": "Santa Rosa", "origin": "Guatemala, honey", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 2, "last_pulled_at": 1795150000,
          "cover": {"id": "c7aaaaaaaaaaaaa", "url": "/files/c7aaaaaaaaaaaaa"}}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()

    static let art: [String: (image: UIImage, cutout: Bool)] = [
        "tallcutout00001": (cutout(CGSize(width: 81, height: 112)), true),
        "squarecutout001": (cutout(CGSize(width: 120, height: 120)), true),
        "widecutout00001": (cutout(CGSize(width: 160, height: 90)), true),
        "coverphoto00001": (cover, false),
    ]

    /// A bag cutout on a transparent background: a crema bag with a dark
    /// label and a band at its foot, so a cropped bottom would show.
    static func cutout(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(Palette.crema).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: min(size.width, size.height) * 0.12).fill()
            UIColor(Palette.text).setFill()
            context.fill(CGRect(x: size.width * 0.16, y: size.height * 0.36, width: size.width * 0.68, height: size.height * 0.26))
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: size.width * 0.16, y: size.height * 0.84, width: size.width * 0.68, height: size.height * 0.08))
        }
    }

    /// A landscape cover photo, which fills its tile.
    static let cover: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 200, height: 140)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemBrown.setFill()
            UIBezierPath(ovalIn: CGRect(x: 60, y: 30, width: 80, height: 80)).fill()
        }
    }()
}

#Preview("Bean rows, light") {
    WebBeanRowSamples().preferredColorScheme(.light)
}

#Preview("Bean rows, dark") {
    WebBeanRowSamples().preferredColorScheme(.dark)
}
#endif
