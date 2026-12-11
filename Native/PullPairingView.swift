#if os(iOS)
import SwiftUI

enum PullPairingStep {
    case scan, manual, confirm(PullPairingRequest)
}

struct PullPairingPresentation: Identifiable {
    let id = UUID()
    let step: PullPairingStep
}

struct PullPairingChoices: View {
    let select: (PullPairingStep) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("In Pull Web, open Settings → Pair a phone")
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
            Button("Scan pairing QR", systemImage: "qrcode.viewfinder") { select(.scan) }
                .pullProminentGlassButton()
            Button("Enter code manually") { select(.manual) }
                .buttonStyle(.plain)
                .padding(.vertical, 8)
        }
    }
}

struct PullPairingView: View {
    let library: PullWebLibrary
    let didPair: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step: PullPairingStep
    @State private var reviewed: PullPairingRequest?
    @State private var host: String
    @State private var code = ""
    @State private var task: Task<Void, Never>?
    @State private var message: String?
    @FocusState private var focus: Field?

    private enum Field { case server, code }

    init(library: PullWebLibrary, step: PullPairingStep, didPair: @escaping () -> Void) {
        self.library = library
        self.didPair = didPair
        _step = State(initialValue: step)
        _host = State(initialValue: library.credential?.origin.absoluteString ?? "")
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .scan:
                    PullQRScanner { request in
                        message = nil
                        reviewed = request
                    } manual: {
                        step = .manual
                    }
                case .manual:
                    Form {
                        Section("Server address") {
                            TextField("Server address", text: $host, prompt: Text(verbatim: "https://server.example"))
                                .keyboardType(.URL)
                                .textContentType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityLabel("Server address")
                                .focused($focus, equals: .server)
                                .submitLabel(.next)
                                .onSubmit { focus = .code }
                        }
                        Section("Pairing code") {
                            TextField("Pairing code", text: $code, prompt: Text("Code"))
                                .textContentType(.oneTimeCode)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .code)
                                .submitLabel(.continue)
                                .onSubmit(review)
                        }
                        Button("Review pairing", action: review)
                            .pullProminentGlassButton()
                            .disabled(host.isEmpty || code.isEmpty)
                        if let message { Text(message).foregroundStyle(Palette.muted) }
                    }
                case let .confirm(request):
                    confirmation(request)
                }
            }
            .navigationTitle("Pair with Pull Web")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $reviewed) { request in
                confirmation(request)
                    .navigationTitle("Pair with Pull Web")
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationBarBackButtonHidden(task != nil)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(task != nil)
                }
            }
        }
        .interactiveDismissDisabled(task != nil)
    }

    private func change(to next: PullPairingStep) {
        message = nil
        step = next
        reviewed = nil
    }

    private func review() {
        do {
            let request = try PullPairingRequest(host: host, code: code)
            focus = nil
            code = ""
            message = nil
            reviewed = request
        } catch { message = PullWebError.message(error) }
    }

    private func confirmation(_ request: PullPairingRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Confirm server").font(.headline)
                Text(request.origin.absoluteString)
                    .accessibilityIdentifier("pairing-origin")
                if request.origin.scheme == "http" {
                    Label("HTTP is unencrypted. Pair only on a network you trust.", systemImage: "lock.open")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
                Button {
                    pair(request)
                } label: {
                    HStack(spacing: 8) {
                        if task != nil { ProgressView().tint(Palette.background).accessibilityHidden(true) }
                        Text(task != nil ? "Pairing…" : library.credential == nil ? "Pair this device" : "Replace pairing")
                    }
                    .frame(maxWidth: .infinity)
                }
                .pullProminentGlassButton()
                if let message { Text(message).foregroundStyle(Palette.muted) }
                Button("Scan another QR") { change(to: .scan) }
                Button("Enter code manually") {
                    host = request.origin.absoluteString
                    change(to: .manual)
                }
            }
            .padding(24)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .disabled(task != nil)
        }
        .background(Palette.background)
    }

    private func pair(_ request: PullPairingRequest) {
        message = nil
        task = Task {
            defer { task = nil }
            do {
                try await library.pair(request)
                didPair()
                dismiss()
            } catch is PairingCodeRejected {
                message = "That code is wrong, used, or expired. Make a new one in Pull Web."
            } catch {
                if !Task.isCancelled { message = PullWebError.message(error) }
            }
        }
    }
}

enum PullAppearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// Every window of the app, sheets and full-screen covers included.
    /// Always an explicit light or dark: going back to `.unspecified` did
    /// not bring the system appearance back. For System, the scene's own
    /// style is the phone's setting (window overrides sit below it).
    @MainActor func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            PullAppearance.observe(scene)
            let system = scene.traitCollection.userInterfaceStyle
            let style = self == .system ? (system == .light ? .light : .dark) : interfaceStyle
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    static var stored: PullAppearance {
        UserDefaults.standard.string(forKey: "pullAppearance").flatMap(PullAppearance.init) ?? .system
    }

    @MainActor private static var observed = Set<ObjectIdentifier>()

    /// Follows the phone switching light and dark (Control Center, automatic
    /// at sunset) while the app is open or in the background.
    @MainActor private static func observe(_ scene: UIWindowScene) {
        guard observed.insert(ObjectIdentifier(scene)).inserted else { return }
        scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (_: UIWindowScene, _: UITraitCollection) in
            if stored == .system { stored.apply() }
        }
    }
}

struct PullSettingsView: View {
    let library: PullWebLibrary
    let select: (PullPairingStep) -> Void
    @AppStorage("pullAppearance") private var appearance = PullAppearance.system
    @State private var confirmForget = false
    @State private var error: String?

    var body: some View {
        Form {
            Section("General") {
                Picker(selection: $appearance) {
                    ForEach(PullAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                .pickerStyle(.navigationLink)
                if library.credential != nil {
                    NavigationLink {
                        PullTimeZoneSettings(library: library, session: library.sessionID)
                    } label: {
                        Label("Time zone", systemImage: "globe")
                    }
                }
            }
            Section {
                if let credential = library.credential {
                    LabeledContent {
                        Text(displayURL(credential.origin)).lineLimit(1).truncationMode(.middle)
                    } label: {
                        Label("Server", systemImage: "server.rack")
                    }
                }
                Button { select(.scan) } label: {
                    Label(library.credential == nil ? "Scan pairing QR" : "Pair again with a QR code", systemImage: "qrcode.viewfinder")
                }
                Button { select(.manual) } label: {
                    Label("Enter pairing code", systemImage: "keyboard")
                }
                if library.credential != nil {
                    Button(role: .destructive) { confirmForget = true } label: {
                        Label("Forget pairing on this device", systemImage: "xmark.circle")
                            .foregroundStyle(.red)
                    }
                }
                if let error { Text(error).foregroundStyle(Palette.muted) }
            } header: {
                Text("Pull Web")
            } footer: {
                Text("To pair, open Settings → Pair a phone in Pull Web.")
            }
            if library.credential != nil {
                PullServerSettings(library: library, session: library.sessionID)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .navigationTitle("Settings")
        .confirmationDialog("Forget the pairing on this device?", isPresented: $confirmForget) {
            Button("Forget pairing", role: .destructive) {
                do { try library.forget() }
                catch { self.error = PullWebError.message(error) }
            }
        } message: {
            Text("You can revoke the device from Pull Web Settings.")
        }
    }
}
#endif
