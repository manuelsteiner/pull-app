#if os(iOS) && DEBUG
import SwiftUI

/// The Beans list's rows for a new bag, a started bag, a finished bag, a bag
/// with filter brews only (not new), one without a bag size (no grams), bags
/// with a tall (81 × 112), square and wide cutout, which stand on the row
/// and must stay whole in their box, and one with a cover photo, in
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
        let json = """
        [{"id": "newbag000000001", "name": "Hartume", "origin": "Ethiopia, natural", "roaster": {"name": "Example Roasters"},
          "target_g": 40, "shots": 0, "brews": 0, "grams_left": 250, "archived_at": null},
         {"id": "started00000001", "name": "La Palma", "origin": "Colombia, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 5, "last_pulled_at": 1795150000, "grams_left": 163.6},
         {"id": "finished0000001", "name": "Kiamabara", "origin": "Kenya, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 38, "shots": 0, "archived_at": 1795150000, "grams_left": 40},
         {"id": "tallcutout00001", "name": "Gesha Village Lot 74 Extra Long Name", "origin": "Ethiopia, washed",
          "roaster": {"name": "Example Roasters"}, "target_g": 36, "shots": 0, "brews": 2, "grams_left": 1000,
          "cutout": {"id": "c4aaaaaaaaaaaaa", "url": "/files/c4aaaaaaaaaaaaa"}},
         {"id": "squarecutout001", "name": "Huila Decaf", "origin": "Colombia, sugarcane", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 3, "last_pulled_at": 1795150000, "grams_left": 52,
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
