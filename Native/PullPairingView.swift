#if os(iOS)
import SwiftUI

enum PullPairingStep {
    case scan, manual, confirm(PullPairingRequest)
}

struct PullPairingPresentation: Identifiable {
    let id = UUID()
    let step: PullPairingStep
}

struct PullPrimaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var loading = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(Palette.background)
            .tint(Palette.background)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background((isEnabled && !configuration.isPressed) || loading ? Palette.text : Palette.muted,
                        in: Capsule())
            .contentShape(Capsule())
    }
}

struct PullPairingChoices: View {
    let select: (PullPairingStep) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("In pull-web, open Settings → Pair a phone")
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
            Button("Scan pairing QR", systemImage: "qrcode.viewfinder") { select(.scan) }
                .pullProminentGlassButton(fallback: PullPrimaryActionStyle())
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
                        TextField("https://server.example", text: $host)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityLabel("Server address")
                            .focused($focus, equals: .server)
                            .submitLabel(.next)
                            .onSubmit { focus = .code }
                        TextField("Pairing code", text: $code)
                            .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .code)
                            .submitLabel(.continue)
                            .onSubmit(review)
                        Button("Review pairing", action: review)
                            .pullProminentGlassButton(fallback: PullPrimaryActionStyle())
                            .disabled(host.isEmpty || code.isEmpty)
                        if let message { Text(message).foregroundStyle(Palette.muted) }
                    }
                case let .confirm(request):
                    confirmation(request)
                }
            }
            .navigationTitle("Pair with pull-web")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $reviewed) { request in
                confirmation(request)
                    .navigationTitle("Pair with pull-web")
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
                .pullProminentGlassButton(fallback: PullPrimaryActionStyle(loading: task != nil))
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
                message = "That code is wrong, used, or expired. Make a new one in pull-web."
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

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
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
                Picker("Appearance", selection: $appearance) {
                    ForEach(PullAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.navigationLink)
                if library.credential != nil {
                    NavigationLink("Time zone") {
                        PullTimeZoneSettings(library: library, session: library.sessionID)
                    }
                }
            }
            Section("pull-web") {
                if let credential = library.credential {
                    LabeledContent("Paired server", value: credential.origin.absoluteString)
                    Button("Forget pairing on this device", role: .destructive) { confirmForget = true }
                }
                PullPairingChoices(select: select).frame(maxWidth: .infinity)
                if let error { Text(error).foregroundStyle(Palette.muted) }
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
            Text("You can revoke the device from pull-web Settings.")
        }
    }
}
#endif
