#if DEBUG
import SwiftUI

/// Brew's screens without a scale or a server, for screenshots: launch
/// with `-BrewSnapshot ready|armed|running|done` (add `-BrewSnapshotDark`
/// on iOS for the dark appearance). `-BrewSnapshotVariant unpoured` (done:
/// the scale saw no pour), `lost` (running: the scale went away), `pull`
/// (Pull's ready screen, to line it up with Brew's, and on the watch for
/// the toolbar; La Palma has a
/// 36 g target) or, on the watch, `mirror` (a brew running on the
/// iPhone). `-BrewSnapshotDimmed` on the watch: as with the wrist
/// down (isLuminanceReduced).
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

    static var variant: String? {
        guard let index = arguments.firstIndex(of: "-BrewSnapshotVariant"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private static var dimmed: Bool { arguments.contains("-BrewSnapshotDimmed") }

    @State private var brew = BrewController()
    #if os(iOS)
    @State private var activity = PullLiveActivity()
    #endif
    @State private var observer = ShotStopperObserver()
    @State private var staged = false

    var body: some View {
        Group {
            if staged {
                #if os(watchOS)
                Group {
                    if Self.variant == "mirror" {
                        NavigationStack { BrewMirrorScreen(mirror: Self.mirror) }
                    } else if Self.variant == "pull" {
                        NavigationStack {
                            OwnedPullControls(observer: observer, credential: Self.credential, beans: Self.beans,
                                              openSettings: {})
                                .toolbar { ToolbarItem(placement: .topBarTrailing) { WatchModeButton(current: .pull, dimmed: Self.dimmed) {} } }
                        }
                    } else {
                        NavigationStack {
                            BrewControls(brew: brew, observer: observer, credential: Self.credential, beans: Self.beans,
                                         openSettings: {})
                                .toolbar { ToolbarItem(placement: .topBarTrailing) { WatchModeButton(current: .brew, dimmed: Self.dimmed) {} } }
                        }
                    }
                }
                .environment(\.colorScheme, .dark)
                .tint(Palette.watchControl)
                .environment(\.isLuminanceReduced, Self.dimmed)
                #else
                VStack(spacing: 0) {
                    Picker("Mode", selection: .constant(Self.variant == "pull" ? PullMode.pull : .brew)) {
                        ForEach(PullMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .padding(.top, 6)
                    .opacity(brew.busy ? 0 : 1)
                    if Self.variant == "pull" {
                        OwnedPullControls(observer: observer, credential: Self.credential, beans: Self.beans)
                    } else {
                        BrewControls(brew: brew, observer: observer, credential: Self.credential, beans: Self.beans)
                    }
                }
                .environment(\.colorScheme, Self.arguments.contains("-BrewSnapshotDark") ? .dark : .light)
                .background(Palette.background.ignoresSafeArea())
                #endif
            } else {
                Color.clear
            }
        }
        .onAppear {
            brew.debugStage(Self.requested ?? .ready, variant: Self.variant)
            #if os(iOS)
            // `-BrewSnapshotActivity`: a brew's Live Activity, 1:22 in, to check
            // the Lock Screen card and the Dynamic Island's timer.
            if Self.arguments.contains("-BrewSnapshotActivity") {
                Task {
                    // Live Activities start only from an active app.
                    try? await Task.sleep(for: .seconds(1.5))
                    await activity.removeOrphans()
                    activity.beginBrew(startedAt: .now.addingTimeInterval(-82), waterTargetGrams: 250, brewer: "V60",
                                       step: "Pour to 250 g")
                    try? await Task.sleep(for: .seconds(2.5))
                    activity.brewSample(weightDecigrams: 1912, step: "Pour to 250 g", force: true)
                    print("Brew snapshot activity: \(activity.debugDescription)")
                }
            }
            #endif
            staged = true
        }
    }

    #if os(watchOS)
    static let mirror = BrewMirror(
        phase: .running, startedAt: .now.addingTimeInterval(-82), sentAt: .now, weightDg: 1912, targetDg: 2500, doseDg: 150,
        step: "Pour to 250 g in slow circles, then swirl so the bed lies flat (drawdown 2:30 to 3:00)",
        next: "1:45 Stir, then let it draw down", bean: "Kiamba Ridge")
    #endif

    /// Nowhere: the lists and defaults fail fast, the staged setup stays.
    static let credential = PullWebCredential(origin: URL(string: "http://127.0.0.1:9")!, deviceID: "debug", token: "debug")

    static let beans: [WebBean] = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
        [{"id": "filterbag000001", "name": "Kiamba Ridge", "origin": "Kenya, washed", "roasting_type": "filter",
          "brews": 3, "last_brewed_at": 1795150000},
         {"id": "omnibag00000001", "name": "La Palma", "origin": "Colombia, honey", "roasting_type": "omni", "brews": 0, "target_g": 36}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()
}
#endif
