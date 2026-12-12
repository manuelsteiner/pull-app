#if os(iOS) && DEBUG
import SwiftUI

/// The Beans list's rows for a new bag, a started bag and a finished bag, in
/// light and dark: the Xcode previews below, and on a simulator with the
/// launch argument `-PullBeanRowSnapshot` (for screenshots without a server).
struct WebBeanRowSnapshot: View {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-PullBeanRowSnapshot") }

    var body: some View {
        VStack(spacing: 0) {
            WebBeanRowSamples().environment(\.colorScheme, .light)
            WebBeanRowSamples().environment(\.colorScheme, .dark)
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

private struct WebBeanRowSamples: View {
    var body: some View {
        List {
            Section {
                ForEach(Self.beans) { bean in
                    WebBeanRow(bean: bean) { SampleArt() }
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
          "target_g": 38, "shots": 0, "archived_at": 1795150000}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()
}

/// WebBeanArtwork's placeholder, without a library to load from.
private struct SampleArt: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Palette.text.opacity(0.055))
            Image("BeanBag").resizable().scaledToFit()
                .frame(width: 52 * 0.43, height: 52 * 0.43)
                .foregroundStyle(Palette.muted)
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }
}

#Preview("Bean rows, light") {
    WebBeanRowSamples().preferredColorScheme(.light)
}

#Preview("Bean rows, dark") {
    WebBeanRowSamples().preferredColorScheme(.dark)
}
#endif
