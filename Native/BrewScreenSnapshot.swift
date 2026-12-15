#if DEBUG
import SwiftUI

/// Brew's screens without a scale or a server, for screenshots: launch
/// with `-BrewSnapshot ready|armed|running|done` (add `-BrewSnapshotDark`
/// on iOS for the dark appearance).
struct BrewScreenSnapshot: View {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static var requested: BrewController.Screen? {
        guard let index = arguments.firstIndex(of: "-BrewSnapshot"), arguments.indices.contains(index + 1) else { return nil }
        switch arguments[index + 1] {
        case "armed": return .armed
        case "running": return .running
        case "done": return .done
        default: return .ready
        }
    }

    @State private var brew = BrewController()
    @State private var observer = ShotStopperObserver()
    @State private var staged = false

    var body: some View {
        Group {
            if staged {
                #if os(watchOS)
                NavigationStack {
                    BrewControls(brew: brew, observer: observer, credential: Self.credential, beans: Self.beans,
                                 openSettings: {})
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {} label: { PullModeGlyph(mode: .brew, size: 18) }
                            }
                        }
                }
                #else
                VStack(spacing: 0) {
                    Picker("Mode", selection: .constant(PullMode.brew)) {
                        ForEach(PullMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .padding(.top, 6)
                    .opacity(brew.busy ? 0 : 1)
                    BrewControls(brew: brew, observer: observer, credential: Self.credential, beans: Self.beans)
                }
                .environment(\.colorScheme, Self.arguments.contains("-BrewSnapshotDark") ? .dark : .light)
                .background(Palette.background.ignoresSafeArea())
                #endif
            } else {
                Color.clear
            }
        }
        .onAppear {
            brew.debugStage(Self.requested ?? .ready)
            staged = true
        }
    }

    /// Nowhere: the lists and defaults fail fast, the staged setup stays.
    static let credential = PullWebCredential(origin: URL(string: "http://127.0.0.1:9")!, deviceID: "debug", token: "debug")

    static let beans: [WebBean] = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
        [{"id": "filterbag000001", "name": "Kiamba Ridge", "origin": "Kenya, washed", "roasting_type": "filter",
          "brews": 3, "last_brewed_at": 1795150000},
         {"id": "omnibag00000001", "name": "La Palma", "origin": "Colombia, honey", "roasting_type": "omni", "brews": 0}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()
}
#endif
