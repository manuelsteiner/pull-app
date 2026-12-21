#if DEBUG
import SwiftUI

/// Brew's screens without a scale or a server, for screenshots: launch
/// with `-BrewSnapshot ready|armed|running|done` (add `-BrewSnapshotDark`
/// on iOS for the dark appearance). `-BrewSnapshotVariant unpoured` (done:
/// the scale saw no pour), `lost` (running: the scale went away), `pull`
/// (Pull's ready screen, to line it up with Brew's, and on the watch for
/// the toolbar; La Palma has a
/// 36 g target) or, on the watch, `mirror` (a brew running on the
/// iPhone). `bag` and `pull-bag`: the carousel held mid-swipe, the bag's
/// art over the number; `bag-settle` and `pull-bag-settle`: the bag, then
/// its morph into the numbers. Done: `longer`, `shorter`, `minute`, `same`
/// (the last brew like it was 3:00, 3:30, 2:00, 3:16.9). `-BrewSnapshotDimmed` on the watch: as with the wrist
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

    /// The watch's machine settings against a stand-in server.
    static var machine: Bool {
        guard let index = arguments.firstIndex(of: "-BrewSnapshot"), arguments.indices.contains(index + 1) else { return false }
        return arguments[index + 1] == "machine"
    }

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
                    if Self.machine {
                        // `-BrewSnapshot machine -PullDebugOrigin <stand-in>`: Machine
                        // settings, opened on the first machine.
                        // The simulator reports the scene inactive; the reads and
                        // commands only run while it is active.
                        NavigationStack { WatchMachinesSettings(link: .shared, canEdit: true) }
                            .environment(observer)
                            .environment(\.scenePhase, .active)
                    } else if Self.variant == "setup" || Self.variant?.hasPrefix("temperature") == true {
                        // `-BrewSnapshotVariant setup`: Next brew; `temperature`
                        // (`temperature-unset`): its Temperature page.
                        let sheet = BrewWatchSetupSheet(brew: brew, credential: nil, beanID: nil)
                        if Self.variant == "setup" { sheet } else { sheet.debugTemperaturePage }
                    } else if Self.variant == "mirror" {
                        NavigationStack { BrewMirrorScreen(mirror: Self.mirror) }
                    } else if Self.pull {
                        NavigationStack {
                            OwnedPullControls(observer: observer, credential: Self.credential, beans: Self.shownBeans,
                                              openSettings: {})
                                .toolbar { ToolbarItem(placement: .topBarTrailing) { WatchModeButton(current: .pull, dimmed: Self.dimmed) {} } }
                        }
                    } else {
                        NavigationStack {
                            BrewControls(brew: brew, observer: observer, credential: Self.credential, beans: Self.shownBeans,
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
                    Picker("Mode", selection: .constant(Self.pull ? PullMode.pull : .brew)) {
                        ForEach(PullMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .padding(.top, 6)
                    .opacity(brew.busy ? 0 : 1)
                    if Self.pull {
                        OwnedPullControls(observer: observer, credential: Self.credential, beans: Self.shownBeans)
                    } else {
                        BrewControls(brew: brew, observer: observer, credential: Self.credential, beans: Self.shownBeans)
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
            if Self.bags { Self.seedBags() }
            PullReadyBag.debugPaging = Self.variant == "bag" || Self.variant == "pull-bag"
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

    /// Pull's ready screen in place of Brew's.
    private static var pull: Bool { variant?.hasPrefix("pull") == true }
    /// The beans have bag art (seeded, no server).
    private static var bags: Bool { variant?.contains("bag") == true }

    private static var shownBeans: [WebBean] { bags ? bagBeans : beans }

    static let bagBeans: [WebBean] = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
        [{"id": "filterbag000001", "name": "Kiamba Ridge", "origin": "Kenya, washed", "roasting_type": "omni",
          "brews": 3, "last_brewed_at": 1795150000, "target_g": 36, "cutout": {"url": "/files/debugbagart0001"}},
         {"id": "omnibag00000001", "name": "La Palma", "origin": "Colombia, honey", "roasting_type": "omni",
          "brews": 0, "target_g": 40, "cutout": {"url": "/files/debugbagart0002"}}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()

    /// A bag for each bean: the bag glyph in a colour of its own.
    @MainActor private static func seedBags() {
        for (path, color) in [("/files/debugbagart0001", Color(red: 0.55, green: 0.32, blue: 0.22)),
                              ("/files/debugbagart0002", Color(red: 0.30, green: 0.45, blue: 0.38))] {
            let art = Image("BeanBagFill").resizable().renderingMode(.template).scaledToFit()
                .foregroundStyle(color).frame(width: 120, height: 150)
            let renderer = ImageRenderer(content: art)
            renderer.scale = 2
            guard let image = renderer.cgImage else { continue }
            PullWebAPI.debugSeedThumbnail(origin: credential.origin, path: path, cutout: true,
                                          image: UIImage(cgImage: image, scale: 2, orientation: .up))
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
         {"id": "omnibag00000001", "name": "La Palma", "origin": "Colombia, honey", "roasting_type": "omni", "brews": 0, "target_g": 36}]
        """
        return (try? decoder.decode([WebBean].self, from: Data(json.utf8))) ?? []
    }()
}
#endif
