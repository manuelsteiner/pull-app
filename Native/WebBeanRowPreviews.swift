#if os(iOS) && DEBUG
import SwiftUI

/// The Beans list's rows for a new bag, a started bag, a finished bag and a
/// new bag with a tall cutout (254 × 400, which must stay in its box), in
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
                        WebBeanArtFrame(image: bean.cutout == nil ? nil : Self.tallCutout, size: 52)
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
          "target_g": 40, "shots": 0, "archived_at": null},
         {"id": "started00000001", "name": "La Palma", "origin": "Colombia, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 36, "shots": 5, "last_pulled_at": 1795150000},
         {"id": "finished0000001", "name": "Kiamabara", "origin": "Kenya, washed", "roaster": {"name": "Example Roasters"},
          "target_g": 38, "shots": 0, "archived_at": 1795150000},
         {"id": "tallcutout00001", "name": "Gesha Village Lot 74 Extra Long Name", "origin": "Ethiopia, washed",
          "roaster": {"name": "Example Roasters"}, "target_g": 36, "shots": 0,
          "cutout": {"id": "c4aaaaaaaaaaaaa", "url": "/files/c4aaaaaaaaaaaaa"}}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()

    /// A tall bag cutout, 254 × 400 pt, on a transparent background.
    static let tallCutout: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 254, height: 400), format: format).image { context in
            UIColor(Palette.crema).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 254, height: 400), cornerRadius: 24).fill()
            UIColor(Palette.text).setFill()
            context.fill(CGRect(x: 40, y: 150, width: 174, height: 100))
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
