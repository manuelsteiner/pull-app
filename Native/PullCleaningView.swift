import SwiftUI

struct PullCleaningView: View {
    typealias Program = ShotStopperObserver.CleaningProgram

    let observer: ShotStopperObserver
    @Binding var selection: Program?
    let startEnabled: Bool
    let stopEnabled: Bool
    let start: (Program) -> Void
    let stop: () -> Void
    let close: () -> Void
    @State private var confirmation: Confirmation?

    private enum Confirmation: Identifiable {
        case start(Program), stop

        var id: String { title }
        var stopping: Bool {
            if case .stop = self { return true }
            return false
        }
        var title: String {
            switch self {
            case .start(let program): "Start \(program.title.lowercased())"
            case .stop: "Stop cleaning"
            }
        }
    }

    var body: some View {
        Group {
            if let cleaning = observer.ownedCleaning {
                progress(cleaning.progress)
            } else if let program = observer.startingCleaning {
                VStack(spacing: 8) {
                    Text(program.title).font(.headline)
                    Text(observer.connection).font(.footnote).foregroundStyle(Palette.muted)
                }
            } else if let result = observer.cleaningResult {
                done(result)
            } else if let selection {
                preparation(selection)
            } else {
                programs
            }
        }
        .frame(maxWidth: 430, maxHeight: .infinity)
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { action in
            Button(action.title) {
                switch action {
                case .start(let program): start(program)
                case .stop: stop()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var programs: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("Clean").font(.headline)
                ForEach([Program.timedFlush, .water, .detergent]) { program in
                    Button {
                        observer.dismissCommandFeedback()
                        selection = program
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(program.title).font(.subheadline.weight(.medium))
                                Text(timing(program)).font(.caption).foregroundStyle(Palette.muted)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
                Button("Back", action: close).pullGlassButton(tint: Palette.crema, fallback: .plain).foregroundStyle(Palette.crema)
            }
        }
    }

    private func timing(_ program: Program) -> String {
        switch program {
        case .timedFlush: "2 s"
        case .water: "5 × 10 s on, 10 s off"
        case .detergent: "8 × 10 s on, 10 s off"
        }
    }

    private func preparation(_ program: Program) -> some View {
        VStack(spacing: 7) {
            Button("Back") {
                observer.dismissCommandFeedback()
                selection = nil
            }
            .pullGlassButton(tint: Palette.crema, fallback: .plain)
            .foregroundStyle(Palette.crema)
            hold(.start(program), title: "Hold to start", enabled: startEnabled) {
                VStack(spacing: 6) {
                    Image(systemName: program == .timedFlush ? "drop" : "circle.circle")
                        .foregroundStyle(Palette.crema)
                        .accessibilityHidden(true)
                    Text(program.title).font(.headline)
                    Text(program.preparation).font(.footnote)
                    Text(timing(program)).font(.caption).foregroundStyle(Palette.muted)
                }
            }
            if let feedback = observer.commandFeedback {
                Text(feedback).font(.footnote).foregroundStyle(Palette.crema)
            } else if !startEnabled {
                Text("Cleaning unavailable").font(.footnote).foregroundStyle(Palette.muted)
            }
        }
    }

    private func progress(_ run: ExternalCleaningObservation) -> some View {
        hold(.stop, title: "Hold to stop", enabled: stopEnabled && observer.canStopCleaning) {
            VStack(spacing: 7) {
                Text(run.program.title).font(.headline)
                let seconds = run.phase == .waterOn ? run.program.onSeconds : run.program.offSeconds
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let end = (observer.cleaningPhaseStartedAt ?? context.date).addingTimeInterval(Double(seconds))
                    PullMetric(value: String(Int(ceil(max(0, end.timeIntervalSince(context.date))))), unit: "s", size: 46)
                }
                Text(run.phase == .waterOn ? "Water on" : "Pause").font(.footnote)
                if let cycle = run.cycleLabel { Text(cycle).font(.footnote.monospacedDigit()).foregroundStyle(Palette.muted) }
                if observer.awaitingCommandConfirmation {
                    Text("Confirming stop…").font(.footnote).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private func done(_ result: ShotStopperObserver.CleaningResult) -> some View {
        let detergentFinished = result == .completed(.detergent)
        return VStack(spacing: 8) {
            hold(.start(.water), title: "Hold to backflush with water", enabled: detergentFinished && startEnabled) {
                VStack(spacing: 6) {
                    switch result {
                    case .completed(let program):
                        Image(systemName: "checkmark").foregroundStyle(Palette.crema).accessibilityHidden(true)
                        Text("\(program.title) done").font(.headline)
                        if detergentFinished {
                            Text("Rinse the blind basket, then backflush with water to wash the detergent out.").font(.footnote)
                        } else if program == .water {
                            Text("Swap back to your basket.").font(.footnote)
                        }
                        if let message = observer.outbox.careMessage, !observer.careStorageFailed {
                            Text(message).font(.caption).foregroundStyle(Palette.muted)
                        }
                    case .stopped:
                        Text("Cleaning stopped").font(.headline)
                    case .unconfirmed:
                        Text("Cleaning outcome unknown").font(.headline)
                        Text("Check the machine.").font(.footnote).foregroundStyle(Palette.muted)
                    }
                    if let feedback = observer.commandFeedback {
                        Text(feedback).font(.footnote).foregroundStyle(Palette.crema)
                    }
                }
            }
            if observer.careStorageFailed {
                Button("Retry saving", action: observer.savePendingCare).foregroundStyle(Palette.crema)
            } else {
                Button("Done", action: close).foregroundStyle(Palette.crema)
            }
        }
        .pullGlassButton(tint: Palette.crema, fallback: .plain)
    }

    private func hold<Content: View>(_ action: Confirmation, title: String, enabled: Bool,
                                     @ViewBuilder content: () -> Content) -> some View {
        let send = {
            switch action {
            case .start(let program): start(program)
            case .stop: stop()
            }
        }
        let layout = content()
        let stopping = action.stopping
        #if os(watchOS)
        return HoldSurface(stopping: stopping, fullScreen: true, enabled: enabled, action: send) { _ in
            VStack(spacing: 8) {
                layout
                if enabled { Text(title).font(.footnote.weight(.medium)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityActions {
            if enabled { Button(title) { confirmation = action } }
        }
        #else
        return VStack(spacing: 12) {
            layout
            if enabled {
                HoldSurface(stopping: stopping, fullScreen: false, enabled: true, action: send) { _ in
                    Text(title).font(.subheadline.weight(.medium)).padding(.horizontal, 22).frame(height: 52)
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { confirmation = action }
            }
        }
        #endif
    }
}
