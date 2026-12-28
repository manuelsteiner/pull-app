#if os(iOS)
import SwiftUI

struct PullRestingWindows: View {
    let library: PullWebLibrary
    let session: UUID
    @State private var operation = WebSettingsOperation()
    @State private var saved: [String: [Int]]?
    @State private var drafts: [String: [String]] = [:]
    @State private var resetting = false
    /// Save or Reset on its way, for its spinner.
    @State private var writing: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Field?

    private struct Field: Hashable {
        let level: String
        let index: Int
    }

    private let levels = ["light", "medium", "dark"]
    private let suggested = ["light": [10, 21], "medium": [7, 14], "dark": [3, 10]]

    var body: some View {
        PullForm {
            Section {
                Text("Set when beans are best for espresso, in days off roast. A bag can have its own window.")
                    .foregroundStyle(Palette.muted)
                if saved == nil { WebSettingsFeedback(operation: operation, empty: true) }
            }
            if let saved {
                Section("Days off roast") {
                    ForEach(levels, id: \.self) { level in
                        roastRow(level)
                    }
                }
                Section {
                    WebSettingsFeedback(operation: operation)
                    Button(action: save) {
                        PullBusyLabel(busy: writing == "save") { Text("Save") }
                    }
                    .disabled(changes?.isEmpty != false)
                    if saved != suggested || writing == "reset" {
                        Button { resetting = true } label: {
                            PullBusyLabel(busy: writing == "reset") { Text("Reset to suggested") }
                        }
                    }
                } footer: {
                    if saved != suggested {
                        Text("Suggested: light 10–21, medium 7–14, dark 3–10 days off roast.")
                    }
                }
            } else if operation.error != nil {
                Button("Retry") { Task { await load() } }
            }
        }
        .disabled(operation.busy)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Resting windows")
        .toolbar {
            if let focused {
                ToolbarItemGroup(placement: .keyboard) {
                    Stepper("Adjust days") {
                        adjust(focused, by: 1)
                    } onDecrement: {
                        adjust(focused, by: -1)
                    }
                    Spacer()
                    Button("Done") { self.focused = nil }
                }
            }
        }
        .task { await load() }
        .confirmationDialog("Reset all three resting windows?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset to suggested", role: .destructive) { write(NSNull(), key: "reset") }
        }
    }

    private func roastRow(_ level: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    roastTitle(level)
                    field("From", level: level, index: 0)
                    field("To", level: level, index: 1)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        roastTitle(level).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        dayPair(level).frame(maxWidth: 188)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        roastTitle(level)
                        dayPair(level)
                    }
                }
            }
            if let message = problem(for: level) {
                Text(message).font(.footnote).foregroundStyle(Palette.muted)
            }
        }
        .padding(.vertical, 4)
    }

    private func roastTitle(_ level: String) -> some View {
        Text(level.capitalized + " roast").font(.body.weight(.medium))
    }

    private func dayPair(_ level: String) -> some View {
        HStack(spacing: 8) {
            field("From", level: level, index: 0)
            field("To", level: level, index: 1)
        }
    }

    private func field(_ label: String, level: String, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            TextField("Days off roast", text: binding(level, index: index), prompt: Text("Days"))
                .textFieldStyle(.roundedBorder)
                .keyboardType(.numberPad)
                .monospacedDigit()
                .frame(minWidth: 55)
                .focused($focused, equals: Field(level: level, index: index))
                .accessibilityLabel("\(level.capitalized) roast, \(label.lowercased()), days off roast")
                .accessibilityIdentifier("rest-\(level)-\(label.lowercased())")
        }
    }

    private func adjust(_ field: Field, by delta: Int) {
        guard let draft = drafts[field.level]?[field.index],
              let days = Int(draft), (0...365).contains(days),
              (0...365).contains(days + delta) else { return }
        drafts[field.level]?[field.index] = String(days + delta)
    }

    private func binding(_ level: String, index: Int) -> Binding<String> {
        Binding(get: { drafts[level]?[index] ?? "" }, set: { drafts[level]?[index] = $0 })
    }

    private func parsed(_ level: String) -> [Int]? {
        guard let values = drafts[level] else { return nil }
        let days = values.compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard days.count == 2, days.allSatisfy({ (0...365).contains($0) }) else { return nil }
        return days
    }

    private func problem(for level: String) -> String? {
        guard let days = parsed(level) else { return "Enter whole days from 0 to 365." }
        return days[0] <= days[1] ? nil : "From must be on or before To."
    }

    private var changes: [String: [Int]]? {
        guard let saved else { return nil }
        var result: [String: [Int]] = [:]
        for level in levels {
            guard let days = parsed(level), days[0] <= days[1] else { return nil }
            if days != saved[level] { result[level] = days }
        }
        return result
    }

    private func checked(_ result: WebGeneralSettings) throws -> [String: [Int]] {
        var windows: [String: [Int]] = [:]
        for level in levels {
            guard let days = result.restWindows[level], days.count == 2,
                  days[0] >= 0, days[0] <= days[1], days[1] <= 365 else {
                throw PullWebError.invalidResponse
            }
            windows[level] = days
        }
        return windows
    }

    private func accept(_ windows: [String: [Int]]) {
        saved = windows
        drafts = windows.mapValues { $0.map(String.init) }
    }

    private func load() async {
        await operation.run(library, session: session) { credential in
            let result: WebGeneralSettings = try await PullWebAPI.settingsValue(credential, path: ["settings"])
            return try checked(result)
        } apply: { accept($0) }
    }

    private func save() {
        guard let changes, !changes.isEmpty else { return }
        write(changes, key: "save")
    }

    private func write(_ value: Any, key: String) {
        guard !operation.busy else { return }
        Task {
            writing = key
            defer { writing = nil }
            await operation.run(library, session: session, notice: "Resting windows saved.") { credential in
                let result: WebGeneralSettings = try await PullWebAPI.updateSettings(
                    credential, path: ["settings"], method: "PATCH", fields: ["rest_windows": value])
                return try checked(result)
            } apply: { accept($0) }
        }
    }
}
#endif
