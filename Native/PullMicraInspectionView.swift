#if os(iOS)
import SwiftUI

struct PullMicraInspectionView: View {
    let library: PullWebLibrary
    let session: UUID
    let machine: WebMachine
    @Environment(\.scenePhase) private var scenePhase
    @State private var visit = MicraInspection()
    @State private var request: UUID?
    @State private var provisioningMessage: String?

    private var expectedName: String? { MicraReadings.advertisedName(for: machine.serial) }
    private var busy: Bool { request != nil || visit.busy }

    var body: some View {
        Form {
            Section(machine.name) {
                if machine.model.localizedCaseInsensitiveContains("Micra") == false {
                    Text("Local inspection is available for Linea Micra.")
                } else if expectedName == nil {
                    Text("Set the Micra’s serial number in Machine details first.")
                } else if !machine.hasBleToken {
                    Text("Configure the machine’s Bluetooth token first.")
                } else {
                    Button("Read idle Micra") {
                        provisioningMessage = nil
                        request = UUID()
                    }
                    .disabled(busy || scenePhase != .active || library.sessionID != session)
                }
                if busy { Button("Cancel inspection", role: .cancel, action: cancel) }
                if request != nil { ProgressView("Checking machine setup…") }
                if let message = provisioningMessage ?? visit.message { Text(message).font(.footnote) }
            }
            if let result = visit.result, library.sessionID == session {
                Section("Last Bluetooth reading") {
                    LabeledContent("Read at") { Text(result.at, format: .dateTime.hour().minute().second()) }
                    LabeledContent("Mode", value: result.readings.mode.map(machineText) ?? "Unavailable")
                    LabeledContent("Coffee boiler", value: boiler(result.readings.coffee))
                    LabeledContent("Steam boiler", value: boiler(result.readings.steam))
                    LabeledContent("Tank", value: result.readings.water.map { $0 ? "Has water" : "No water" } ?? "Unavailable")
                    LabeledContent("Smart standby", value: standby(result.readings.standby))
                }
            }
            Section {
                Text("Read only when the machine is idle and free from other Bluetooth clients. Pull disconnects when the reading finishes.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
        }
        .navigationTitle("Local Bluetooth")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            if let request { await provision(request) }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { cancel() } }
        .onChange(of: library.sessionID) { _, _ in cancel() }
        .onDisappear(perform: cancel)
    }

    private func provision(_ id: UUID) async {
        defer { if request == id { request = nil } }
        guard let credential = library.credential, library.sessionID == session,
              let expectedName, scenePhase == .active else { return }
        do {
            let machines: [WebMachine] = try await PullWebAPI.settingsValue(credential, path: ["machines"])
            guard let current = machines.first(where: { $0.id == machine.id }),
                  current.model.localizedCaseInsensitiveContains("Micra"),
                  MicraReadings.advertisedName(for: current.serial) == expectedName else {
                if request == id { provisioningMessage = "The machine’s identity changed. Reopen Machine settings." }
                return
            }
            if let cloud = current.cloud, cloud.isCurrent(at: .now), (cloud.status?.brewingSince ?? 0) > 0 {
                if request == id { provisioningMessage = "Pull Web reports a shot in progress. Try again when idle." }
                return
            }
            guard request == id, library.sessionID == session, !Task.isCancelled else { return }
            guard current.hasBleToken, let token = try await PullWebAPI.micraToken(credential, machineID: current.id) else {
                if request == id { provisioningMessage = "No Bluetooth token is configured for this Micra." }
                return
            }
            guard request == id, library.sessionID == session, scenePhase == .active, !Task.isCancelled else { return }
            visit.start(expectedName: expectedName, token: token)
        } catch {
            guard request == id, library.sessionID == session, !Task.isCancelled else { return }
            if !library.handleRevocation(error, credential: credential) {
                provisioningMessage = PullWebError.message(error)
            }
        }
    }

    private func cancel() {
        request = nil
        visit.cancel()
    }

    private func boiler(_ reading: MicraReadings.Boiler?) -> String {
        guard let reading else { return "Unavailable" }
        if reading.isEnabled == false { return "Off" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return "\(reading.current.formatted(format)) → \(reading.target.formatted(format)) °C"
    }

    private func standby(_ reading: MicraReadings.Standby?) -> String {
        guard let reading else { return "Unavailable" }
        if !reading.enabled { return "Off" }
        let basis = reading.mode == "PowerOn" ? "after power on" : "after last pull"
        return "\(reading.minutes) min \(basis)"
    }
}
#endif
