import SwiftUI

#if os(iOS)
struct PhoneWatchPairingSection: View {
    let library: PullWebLibrary
    private let link = WatchPairingLink.shared
    @State private var working = false
    @State private var message: String?

    var body: some View {
        Section("Apple Watch") {
            if let message {
                Text(message).foregroundStyle(Palette.muted)
            } else if case let .paired(origin) = link.reportedState {
                LabeledContent("Watch last reported paired", value: origin)
            } else {
                Text(availability).foregroundStyle(Palette.muted)
            }
            Button("Pair Apple Watch", systemImage: "applewatch") { perform(pair: true) }
                .disabled(working || library.credential == nil || !link.hasWatchApp || !link.reachable)
            Button("Check Watch status", systemImage: "arrow.clockwise") { perform(pair: false) }
                .disabled(working || !link.hasWatchApp || !link.reachable)
            if working { ProgressView("Checking Apple Watch…") }
        }
        .task { link.activate() }
        .onChange(of: link.reachable) { _, _ in
            if !working { message = nil }
        }
    }

    private var availability: String {
        if library.credential == nil { return "Pair this iPhone with Pull Web first." }
        if !link.supported { return "Watch Connectivity is unavailable on this device." }
        if !link.activated { return "Waiting for Watch Connectivity…" }
        if !link.hasWatch { return "Set up an Apple Watch with this iPhone first." }
        if !link.hasWatchApp { return "Install PULL on your Apple Watch first." }
        return "Open PULL Settings on your Apple Watch and keep it awake."
    }

    private func perform(pair: Bool) {
        guard !working else { return }
        working = true
        message = nil
        Task {
            defer { working = false }
            var sentCode = false
            let connection = link.connectionID
            do {
                let state = try await link.request(.status)
                guard pair, state == .unpaired, let credential = library.credential else {
                    describe(state)
                    return
                }
                let pairing: PullPairingRequest
                do { pairing = try await PullWebAPI.makeWatchCode(credential) }
                catch {
                    if !library.handleRevocation(error, credential: credential) {
                        message = PullWebError.message(error)
                    }
                    return
                }
                guard library.credential == credential, connection == link.connectionID else {
                    message = "The pairing connection changed. Open PULL on the Watch and try again."
                    return
                }
                sentCode = true
                describe(try await link.request(.pair(origin: pairing.origin.absoluteString, code: pairing.code)))
            } catch {
                if sentCode && connection == link.connectionID {
                    if case let .paired(origin)? = try? await link.request(.status) {
                        describe(.paired(origin: origin))
                    } else {
                        message = "The Watch didn’t confirm the result. Check Watch status before trying again."
                    }
                } else {
                    message = "Could not reach PULL on Apple Watch. Keep its Settings screen open and try again."
                }
            }
        }
    }

    private func describe(_ state: WatchPairingState) {
        if case let .paired(origin) = state, let credential = library.credential,
           credential.origin.absoluteString != origin {
            message = "The Watch is paired with \(origin). Forget that pairing in Watch Settings before switching servers."
        } else {
            message = state.message
        }
    }
}
#elseif os(watchOS)
struct WatchServerSettings: View {
    let link: WatchPairingLink
    let observer: ShotStopperObserver
    @AppStorage("watchShowsPullCurve") private var showsPullCurve = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmingForget = false

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    WatchMachinesSettings(link: link, canEdit: !observer.controlExecution)
                } label: {
                    Label("Machine settings", systemImage: "switch.2")
                }
                Toggle("Show pull curve", isOn: $showsPullCurve)
                NavigationLink {
                    List {
                        Section("PULL") {
                            LabeledContent("Version", value: version)
                            LabeledContent("Build", value: build)
                        }
                        Section("Connections") {
                            LabeledContent("ShotStopper", value: observer.connection)
                            LabeledContent("iPhone", value: link.reachable ? "Reachable" : "Unavailable")
                            LabeledContent("Pull Web", value: link.inbox.credential == nil ? "Unpaired" : "Paired")
                        }
                    }
                    .navigationTitle("Info")
                } label: {
                    Label("Info", systemImage: "info.circle")
                }
                Section("Pull Web") {
                    if let credential = link.inbox.credential {
                        VStack(alignment: .leading) {
                            Text("Paired with Pull Web")
                            Text(credential.origin.absoluteString).font(.footnote).foregroundStyle(Palette.muted)
                        }
                        Button("Check pairing") { Task { await check() } }
                            .disabled(link.inbox.isBusy)
                        Button("Forget pairing", role: .destructive) { confirmingForget = true }
                            .disabled(link.inbox.isBusy)
                    } else {
                        Text("On your iPhone, open PULL Settings and tap Pair Apple Watch.")
                        Text("Keep this screen open.").font(.footnote).foregroundStyle(Palette.muted)
                    }
                    if link.inbox.isBusy { ProgressView() }
                    if let error = link.inbox.error { Text(error).font(.footnote).foregroundStyle(Palette.muted) }
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Forget Pull Web pairing?", isPresented: $confirmingForget) {
                Button("Forget pairing", role: .destructive) {
                    if link.inbox.forget() { link.publishState() }
                }
            } message: {
                Text("Revoke the old Watch entry in Pull Web if you no longer need it.")
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            link.inbox.acceptingPairing = phase == .active
        }
        .onDisappear { link.inbox.acceptingPairing = false }
        .task(id: scenePhase) {
            if scenePhase == .active { await check() }
        }
    }

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }

    private func check() async {
        await link.inbox.checkPairing()
        link.publishState()
    }
}
#endif
