#if os(iOS)
import SwiftUI

struct PullServerSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @AppStorage(BrewCueHaptic.soundKey) private var brewStepSound = false

    var body: some View {
        Section("Devices") {
            NavigationLink {
                PullMachinesSettings(library: library, session: session)
            } label: {
                Label("Machines", image: "PullMachine")
            }
            NavigationLink {
                PullKettlesSettings(library: library, session: session)
            } label: {
                Label("Kettles", image: "PullKettle")
            }
            NavigationLink {
                PullSettingsInventory(library: library, session: session, kind: .hubs)
            } label: {
                Label("Hubs", image: "PullHub")
            }
            NavigationLink {
                PullSettingsInventory(library: library, session: session, kind: .appleDevices)
            } label: {
                Label("Apple devices", systemImage: "ipad.and.iphone")
            }
        }
        Section("Beans and puck prep") {
            NavigationLink {
                PullRestingWindows(library: library, session: session)
            } label: {
                Label("Resting windows", systemImage: "calendar.badge.clock")
            }
            NavigationLink {
                PullSettingsInventory(library: library, session: session, kind: .grinders)
            } label: {
                Label("Grinders", systemImage: "dial.medium")
            }
            NavigationLink {
                PullSettingsInventory(library: library, session: session, kind: .prep)
            } label: {
                Label("Prep tools", systemImage: "wrench.and.screwdriver")
            }
        }
        Section("Filter brewing") {
            NavigationLink {
                PullBrewersSettings(library: library, session: session)
            } label: {
                Label("Brewers", systemImage: "drop")
            }
            NavigationLink {
                PullRecipesSettings(library: library, session: session)
            } label: {
                Label("Recipes", systemImage: "list.bullet.rectangle")
            }
        }
        Section {
            Toggle(isOn: $brewStepSound) {
                Label("Sound for brew steps", systemImage: "speaker.wave.2")
            }
        } header: {
            Text("On this device")
        } footer: {
            Text("Each recipe step buzzes the phone; this adds a short sound. It follows the silent switch.")
        }
        Section {
            browser("Notifications", "/settings", "notifications", icon: "bell")
            browser("API keys and connections", "/settings", "keys", icon: "key")
            browser("Firmware and maintenance", "/settings/firmware", icon: "cpu")
            browser("All settings", "/settings", icon: "gearshape")
        } header: {
            Text("In Pull Web")
        } footer: {
            Text("These open in your browser.")
        }
    }

    @ViewBuilder private func browser(_ title: String, _ path: String, _ fragment: String? = nil, icon: String) -> some View {
        if let url = webSettingsURL(library, path: path, fragment: fragment) {
            Link(destination: url) {
                HStack {
                    Label(title, systemImage: icon)
                    Spacer()
                    Image(systemName: "arrow.up.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.dim)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint("Opens in your browser")
        }
    }
}

struct PullTimeZoneSettings: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var settings: WebGeneralSettings?
    @State private var zone = ""
    @State private var zones: [WebSettingsZone] = []
    @State private var choosingZone = false
    @State private var query = ""
    /// What runs, for its spinner ("load", "save").
    @State private var running: String?

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: settings == nil)
            if let settings {
                Section {
                    Button { query = ""; choosingZone = true } label: { LabeledContent("Time zone", value: zone) }
                    Button { save() } label: {
                        PullBusyLabel(busy: running == "save") { Label("Save time zone", systemImage: "checkmark") }
                    }
                    .disabled(zone == settings.timeZone)
                }
            }
        }
        .disabled(operation.busy)
        .navigationTitle("Time zone")
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            if running == "load" && settings != nil {
                ProgressView()
            } else {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(operation.busy)
            }
        }
        .sheet(isPresented: $choosingZone) {
            NavigationStack {
                List(zones.filter { query.isEmpty || ("\($0.name) \($0.city) \($0.region)").localizedCaseInsensitiveContains(query) }) { item in
                    Button {
                        zone = item.name
                        choosingZone = false
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.city)
                            Text(item.name).font(.footnote).foregroundStyle(Palette.muted)
                        }
                    }
                    .pullRows()
                }
                .pullForm()
                .searchable(text: $query)
                .navigationTitle("Time zone")
                .toolbar { Button("Cancel") { choosingZone = false } }
            }
        }
    }

    private func load() async {
        struct Zones: Decodable { let timeZones: [WebSettingsZone] }
        guard !operation.busy else { return }
        running = "load"
        defer { running = nil }
        await operation.run(library, session: session) { credential in
            async let general: WebGeneralSettings = PullWebAPI.settingsValue(credential, path: ["settings"])
            async let options: Zones = PullWebAPI.settingsValue(credential, path: ["time-zones"])
            return try await (general, options)
        } apply: { result in
            settings = result.0
            zone = result.0.timeZone
            zones = result.1.timeZones
        }
    }

    private func save() {
        let requested = zone
        guard !operation.busy else { return }
        Task {
            running = "save"
            defer { running = nil }
            await operation.run(library, session: session, notice: "Settings saved.") {
                try await PullWebAPI.updateSettings($0, path: ["settings"], method: "PATCH",
                                                    fields: ["time_zone": requested])
            } apply: { (result: WebGeneralSettings) in
                settings = result
                zone = result.timeZone
                library.applyShotTimeZone(result.timeZone)
            }
        }
    }
}

private struct PullSettingsInventory: View {
    enum Kind {
        case hubs, appleDevices, grinders, prep

        var title: String {
            switch self {
            case .hubs: "Hubs"
            case .appleDevices: "Apple devices"
            case .grinders: "Grinders"
            case .prep: "Prep tools"
            }
        }
    }
    let library: PullWebLibrary
    let session: UUID
    let kind: Kind
    @State private var operation = WebSettingsOperation()
    @State private var entries: [WebSettingsRoster.Entry] = []
    @State private var loaded = false
    @State private var editor: WebInventoryDraft?
    @State private var deviceToRevoke: WebSettingsRoster.Entry?
    /// Refresh or the device being revoked, for its spinner.
    @State private var running: String?

    var body: some View {
        PullForm {
            WebSettingsFeedback(operation: operation, empty: !loaded)
            if loaded {
                switch kind {
                case .hubs:
                    Section("Hubs") {
                        if entries.isEmpty { Text("None configured.").foregroundStyle(Palette.muted) }
                        ForEach(entries) { hub in
                            NavigationLink {
                                PullForm {
                                    if let battery = hub.battery, let text = battery.text {
                                        Section {
                                            LabeledContent {
                                                HStack(spacing: 6) {
                                                    Image(systemName: battery.symbol).accessibilityHidden(true)
                                                    Text(text)
                                                    // Offline: the reading is from its last check-in.
                                                    if hub.online == false, let at = battery.at, at > 0 {
                                                        Text("· \(Date(timeIntervalSince1970: at), style: .relative) ago")
                                                            .foregroundStyle(Palette.muted)
                                                    }
                                                }
                                                .foregroundStyle(battery.low ? Palette.amber : Palette.muted)
                                            } label: { Text("Battery") }
                                        }
                                    }
                                    WebHubNextBean(library: library, hubID: hub.id)
                                    Button("Edit hub", systemImage: "pencil") {
                                        editor = WebInventoryDraft(resource: .hub, entry: hub)
                                    }
                                }
                                .navigationTitle(hub.name)
                            } label: { row(hub) }
                        }
                        browser("Manage hubs in Pull Web", "/settings", "devices")
                    }
                case .appleDevices:
                    Section("Paired devices") {
                        if entries.isEmpty { Text("No paired devices.").foregroundStyle(Palette.muted) }
                        ForEach(entries) { device in
                            deviceRow(device)
                        }
                        browser("Pair or manage devices in Pull Web", "/settings", "devices")
                    }
                case .grinders:
                    rows(entries, resource: .grinder)
                    Button("Add grinder", systemImage: "plus") {
                        editor = WebInventoryDraft(resource: .grinder, entry: nil)
                    }
                    browser("Grinder administration in Pull Web", "/settings/grinders")
                case .prep:
                    rows(entries, resource: .prep)
                    Button("Add prep tool", systemImage: "plus") {
                        editor = WebInventoryDraft(resource: .prep, entry: nil)
                    }
                    browser("Prep tool administration in Pull Web", "/settings/prep")
                }
            }
            if kind == .appleDevices, UIDevice.current.userInterfaceIdiom == .phone {
                PhoneWatchPairingSection(library: library)
            }
        }
        .sheet(item: $editor) { draft in
            WebInventoryEditor(library: library, session: session, draft: draft) {
                Task { await load() }
            }
        }
        .alert("Revoke device access?", isPresented: Binding(
            get: { deviceToRevoke != nil },
            set: { if !$0 { deviceToRevoke = nil } }
        ), presenting: deviceToRevoke) { device in
            Button("Revoke access", role: .destructive) { Task { await revoke(device) } }
            Button("Cancel", role: .cancel) {}
        } message: { device in
            Text("\(device.name) will need to pair again to use Pull Web.")
        }
        .navigationTitle(kind.title)
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            if running == "load" && loaded {
                ProgressView()
            } else {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(operation.busy)
            }
        }
    }

    @ViewBuilder private func rows(_ entries: [WebSettingsRoster.Entry], resource: WebInventoryDraft.Resource) -> some View {
        if entries.isEmpty { Text("None configured.").foregroundStyle(Palette.muted) }
        ForEach(entries) { entry in
            Button {
                editor = WebInventoryDraft(resource: resource, entry: entry)
            } label: {
                GearPictureRow(shown: resource.pictureKind == nil ? nil : entry.pictureShown,
                               kind: resource.pictureKind ?? .prep, archived: entry.archivedAt != nil) {
                    row(entry, uses: resource == .grinder || resource == .prep ? resource : nil)
                }
            }
        }
    }

    private func deviceRow(_ device: WebSettingsRoster.Entry) -> some View {
        let current = device.id == library.credential?.deviceID
        return HStack {
            row(device, currentDevice: current)
            if canRevoke(device) {
                Spacer()
                if running == "revoke-" + device.id { ProgressView().controlSize(.mini) }
                Menu {
                    Button("Revoke access", role: .destructive) { deviceToRevoke = device }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Actions for \(device.name)")
                .disabled(operation.busy)
            }
        }
    }

    /// `uses`: a grinder or prep tool, which shows how many brews used it
    /// ("12 brews", "Used in 1 brew"), espresso and filter together.
    private func row(_ entry: WebSettingsRoster.Entry, currentDevice: Bool = false,
                     uses: WebInventoryDraft.Resource? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PullDefaultName(name: entry.name, isDefault: entry.defaultForNew == true)
            let tags = [
                currentDevice ? "This device" : nil,
                entry.online.map { $0 ? "Online" : "Offline" },
                entry.platform.map { platform in
                    switch platform { case "iphone": "iPhone"; case "ipad": "iPad"; case "watch": "Apple Watch"; default: platform }
                },
                entry.version, entry.archivedAt.map { _ in "Archived" },
                entry.setting.flatMap { $0.isEmpty ? nil : $0 },
                entry.mode.flatMap { $0 == "filter" ? "Filter" : $0 == "both" ? "Espresso and filter" : nil },
                uses.flatMap { resource in
                    entry.shots.map { n in
                        let count = n == 1 ? "1 brew" : "\(n) brews"
                        return resource == .prep ? "Used in \(count)" : count
                    }
                }
            ].compactMap { $0 }
            if !tags.isEmpty || entry.battery?.text != nil {
                HStack(spacing: 0) {
                    Text(tags.joined(separator: " · "))
                    if let battery = entry.battery, let text = battery.text {
                        Text(tags.isEmpty ? "" : " · ")
                        HStack(spacing: 3) {
                            Image(systemName: battery.symbol).accessibilityHidden(true)
                            Text(battery.low ? "Battery \(text)" : text)
                        }
                        .foregroundStyle(battery.low ? Palette.amber : Palette.muted)
                    }
                }
                .font(.footnote).foregroundStyle(Palette.muted)
            }
            if let at = entry.lastSeenAt, at > 0 {
                Text("Last seen \(Date(timeIntervalSince1970: at), style: .relative) ago")
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    private func canRevoke(_ device: WebSettingsRoster.Entry) -> Bool {
        guard let credential = library.credential, device.id != credential.deviceID,
              device.kind == "phone" else { return false }
        // Early app pairings did not store a platform.
        return device.platform.map { ["iphone", "ipad", "watch"].contains($0) } ?? true
    }

    private func revoke(_ device: WebSettingsRoster.Entry) async {
        guard canRevoke(device), entries.contains(where: { $0.id == device.id }), !operation.busy else { return }
        running = "revoke-" + device.id
        defer { running = nil }
        await operation.run(library, session: session, notice: "Device access revoked.") { credential in
            try await PullWebAPI.revokeDevice(credential, id: device.id)
        } apply: { _ in
            entries.removeAll { $0.id == device.id }
        }
    }

    @ViewBuilder private func browser(_ title: String, _ path: String, _ fragment: String? = nil) -> some View {
        if let url = webSettingsURL(library, path: path, fragment: fragment) { Link(title, destination: url) }
    }

    private func load() async {
        guard !operation.busy else { return }
        running = "load"
        defer { running = nil }
        await operation.run(library, session: session) { credential in
            switch kind {
            case .hubs:
                let result: WebSettingsRoster = try await PullWebAPI.settingsValue(credential, path: ["hubs"])
                return result.hubs ?? []
            case .appleDevices:
                let result: WebSettingsRoster = try await PullWebAPI.settingsValue(credential, path: ["devices"])
                return result.devices?.filter { $0.kind != "hub" && $0.kind != "key" } ?? []
            case .grinders:
                let result: WebSettingsRoster = try await PullWebAPI.settingsValue(credential, path: ["grinders"])
                return result.grinders ?? []
            case .prep:
                let result: WebSettingsRoster = try await PullWebAPI.settingsValue(credential, path: ["prep-tools"])
                return result.prepTools ?? []
            }
        } apply: { (result: [WebSettingsRoster.Entry]) in
            entries = result
            loaded = true
        }
    }
}
#endif
