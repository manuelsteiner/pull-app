#if os(iOS)
import SwiftUI

struct WebHubAssignment: Decodable {
    enum Machine: Hashable {
        case unavailable
        case automatic
        case assigned(String)
    }

    let id: String
    let machine: Machine

    private enum CodingKeys: String, CodingKey { case id, machineId }

    init(from decoder: Decoder) throws {
        let value = try decoder.container(keyedBy: CodingKeys.self)
        id = try value.decode(String.self, forKey: .id)
        if value.contains(.machineId) {
            machine = try value.decodeIfPresent(String.self, forKey: .machineId).map(Machine.assigned) ?? .automatic
        } else {
            machine = .unavailable
        }
    }

    static func fetch(_ credential: PullWebCredential, hubID: String) async throws -> Self {
        struct Hubs: Decodable { let hubs: [WebHubAssignment] }
        let roster: Hubs = try await PullWebAPI.settingsValue(credential, path: ["hubs"])
        guard let hub = roster.hubs.first(where: { $0.id == hubID }) else { throw PullWebError.status(404) }
        return hub
    }

    static func save(_ credential: PullWebCredential, hubID: String, machine: Machine) async throws -> Self {
        let value: Any
        switch machine {
        case .unavailable: throw PullWebError.invalidResponse
        case .automatic: value = NSNull()
        case .assigned(let id):
            value = try PullWebAPI.machinePath(id)[1]
        }
        let saved: Self = try await PullWebAPI.updateSettings(
            credential, path: PullWebAPI.settingsRecordPath("hubs", id: hubID),
            method: "PATCH", fields: ["machine_id": value]
        )
        guard saved.id == hubID, saved.machine == machine else { throw PullWebError.invalidResponse }
        return saved
    }
}

struct PullHubMachineAssignment: View {
    let library: PullWebLibrary
    let session: UUID
    let hubID: String
    let hubName: String
    @State private var operation = WebSettingsOperation()
    @State private var saved: WebHubAssignment.Machine?
    @State private var choice = WebHubAssignment.Machine.unavailable
    @State private var machines: [WebMachine] = []
    @State private var feedback: String?
    /// What runs, for its spinner ("load", "save").
    @State private var running: String?

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: saved == nil)
            if let feedback { Text(feedback).font(.footnote) }
            if saved == .unavailable {
                Text("This Pull Web server doesn’t report saved machine assignments. Manage assignments in Pull Web.")
            } else if let saved {
                Section {
                    LabeledContent("Saved assignment", value: name(saved))
                    Picker("Machine", selection: $choice) {
                        Text("Automatic").tag(WebHubAssignment.Machine.automatic)
                        ForEach(machines) { machine in
                            Text(machine.name).tag(WebHubAssignment.Machine.assigned(machine.id))
                        }
                        if case let .assigned(id) = saved, !machines.contains(where: { $0.id == id }) {
                            Text("Unavailable machine").tag(saved)
                        }
                    }
                    Button { Task { await save(expected: saved, requested: choice) } } label: {
                        PullBusyLabel(busy: running == "save") { Text("Save assignment") }
                    }
                        .disabled(choice == saved || choice == .unavailable)
                } header: {
                    Text(hubName)
                } footer: {
                    Text("Automatic uses the only configured machine. With multiple machines, choose one for this hub.")
                }
            }
        }
        .disabled(operation.busy)
        .navigationTitle("Machine assignment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if running == "load" && saved != nil {
                ProgressView()
            } else {
                Button("Refresh") { Task { await load() } }.disabled(operation.busy)
            }
        }
        .task { await load() }
    }

    private func name(_ machine: WebHubAssignment.Machine) -> String {
        switch machine {
        case .automatic: "Automatic"
        case .unavailable: "Unavailable"
        case .assigned(let id): machines.first { $0.id == id }?.name ?? "Unavailable machine"
        }
    }

    private func load() async {
        guard !operation.busy else { return }
        feedback = nil
        running = "load"
        defer { running = nil }
        await operation.run(library, session: session) { credential in
            let hub = try await WebHubAssignment.fetch(credential, hubID: hubID)
            let options: [WebMachine] = hub.machine == .unavailable ? [] :
                try await PullWebAPI.settingsValue(credential, path: ["machines"])
            return (hub, options)
        } apply: { result in
            // Archived machines are never offered; the saved one keeps its
            // name in the picker if it was archived.
            machines = result.1.filter { machine in
                !machine.isArchived || result.0.machine == .assigned(machine.id)
            }
            saved = result.0.machine
            choice = result.0.machine
        }
    }

    private func save(expected: WebHubAssignment.Machine, requested: WebHubAssignment.Machine) async {
        guard !operation.busy, library.sessionID == session else { return }
        feedback = nil
        running = "save"
        defer { running = nil }
        // The form stays while it saves (the controls are disabled); without
        // an answer it needs a refresh before the user can retry.
        var answered = false
        await operation.run(library, session: session) { credential in
            let current = try await WebHubAssignment.fetch(credential, hubID: hubID)
            guard current.machine == expected else { return (current, false) }
            _ = try await WebHubAssignment.save(credential, hubID: hubID, machine: requested)
            return (try await WebHubAssignment.fetch(credential, hubID: hubID), true)
        } apply: { result in
            answered = true
            saved = result.0.machine
            choice = result.0.machine
            feedback = result.1 && result.0.machine == requested
                ? "Assignment saved." : "The server’s assignment changed. Review it before saving again."
        }
        if !answered { saved = nil }
        if saved == nil, operation.error != nil { feedback = "Refresh to confirm the hub’s saved assignment." }
    }
}
#endif
