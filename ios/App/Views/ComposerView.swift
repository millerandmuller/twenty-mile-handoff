import SwiftUI

/// One screen for the medic: status, alert type, the note (dictated or typed), "Write alert".
struct ComposerView: View {
    @Environment(AppModel.self) private var app
    @Bindable var composer: ComposerModel
    @FocusState private var noteFocused: Bool

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
          ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StatusHeader(composer: composer)
                        .id("top")
                    if let u = composer.updating {
                        updateBanner(u)
                    } else {
                        alertTypePicker
                    }
                    noteEditor
                    scenarioMenu
                    writeButton
                    if !composer.error.isEmpty {
                        Text(composer.error).foregroundStyle(Color.flagRed)
                    }
                    if !app.store.rejection.isEmpty {
                        Text(app.store.rejection).foregroundStyle(Color.flagRed)
                    }
                    SentList { alert in
                        app.dictation.stop()
                        composer.startUpdate(alert, store: app.store)
                        withAnimation { scroller.scrollTo("top", anchor: .top) }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.immediately)
          }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .sensoryFeedback(.impact(weight: .light), trigger: app.store.acknowledgements) // "Acknowledged" arrived
            .navigationTitle("Unit \(app.session.unitId)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sign out") { app.session.signOut() }
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { composer.draft != nil },
                set: { if !$0 { composer.discard() } }
            )) {
                ReviewView(composer: composer)
            }
            .alert("Use the cloud?", isPresented: Binding(
                get: { composer.consentPending },
                set: { if !$0 && composer.consentPending { composer.answerConsent(false) } }
            )) {
                Button("Use the cloud") { composer.answerConsent(true) }
                Button("Type it myself", role: .cancel) { composer.answerConsent(false) }
            } message: {
                Text(ComposerModel.consentMessage)
            }
            .onChange(of: app.dictation.transcript) { _, text in
                if app.dictation.isListening { composer.note = text }
            }
        }
        .font(.title3)
    }

    private var alertTypePicker: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(composer.kit.format.alertTypes) { t in
                let selected = composer.alertType == t.key
                Button {
                    composer.alertType = t.key
                } label: {
                    Text(t.label).frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.bordered)
                .tint(selected ? .primary : .secondary)
                .background(selected ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var noteEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $composer.note)
                    .focused($noteFocused)
                    .disabled(composer.writing) // the check compares against exactly what the model saw
                    .frame(minHeight: 150)
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.5)))
                    .accessibilityLabel("Field note")
                if composer.note.isEmpty {
                    Text("Say or type the findings in your own shorthand.")
                        .foregroundStyle(.secondary)
                        .padding(14)
                        .allowsHitTesting(false)
                }
            }
            Button {
                if app.dictation.isListening {
                    app.dictation.stop()
                } else {
                    let note = composer.note
                    Task { await app.dictation.start(after: note) }
                }
            } label: {
                Label(app.dictation.isListening ? "Stop dictation" : "Dictate",
                      systemImage: app.dictation.isListening ? "stop.circle.fill" : "mic.fill")
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.bordered)
            if !app.dictation.error.isEmpty {
                Text(app.dictation.error).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    /// While updating: which alert, and that only what changed is said.
    private func updateBanner(_ u: UpdateTarget) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Update \(u.number) to \(composer.kit.format.alertTypeLabel(u.alertType)), written \(u.writtenAt.formatted(date: .omitted, time: .shortened))")
                .font(.headline)
            Text("Say or type only what changed.").foregroundStyle(.secondary)
            HStack {
                Button("Type it myself") {
                    app.dictation.stop()
                    composer.typeUpdateMyself()
                }
                .buttonStyle(.bordered)
                .disabled(composer.writing)
                Button("Cancel update") { composer.cancelUpdate() }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.5)))
    }

    @ViewBuilder
    private var scenarioMenu: some View {
        if composer.updating != nil {
            let updates = composer.curatedUpdates()
            if !updates.isEmpty {
                Menu {
                    ForEach(updates) { u in
                        Button("\(u.title) (\(u.id))") { composer.note = u.note }
                    }
                } label: {
                    Label("Curated update, no real patient", systemImage: "doc.text").font(.callout)
                }
            }
        } else {
            scenarioPicker
        }
    }

    private var scenarioPicker: some View {
        Menu {
            ForEach(composer.kit.scenarios) { s in
                Button("\(s.title) (\(s.id))") { composer.useScenario(s) }
            }
        } label: {
            Label("Curated scenario, no real patient", systemImage: "doc.text")
                .font(.callout)
        }
    }

    private var writeButton: some View {
        Button {
            app.dictation.stop()
            noteFocused = false // the keyboard is closed when the review and, after it, the list come up
            Task { await composer.write(online: app.connectivity.online, cloudPolicy: app.policy.cloudFallbackEnabled) }
        } label: {
            Text(composer.writingInCloud ? "Writing in the cloud" : composer.writing ? "Writing on device" : (composer.updating == nil ? "Write alert" : "Write update"))
                .font(.title3.bold())
                .frame(maxWidth: .infinity, minHeight: 60)
        }
        .buttonStyle(.borderedProminent)
        .disabled(composer.writing)
    }
}

/// Connection, queue counter, on-device model state and policy.
struct StatusHeader: View {
    @Environment(AppModel.self) private var app
    let composer: ComposerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(app.connectivity.online ? "Online" : "No signal")
                    .fontWeight(.semibold)
                    .foregroundStyle(app.connectivity.online ? Color.okGreen : Color.warnOrange)
                Spacer()
                Text("Queued: \(app.store.queued)")
                    .font(.title2.bold().monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.default, value: app.store.queued)
                    .accessibilityLabel("Queued alerts: \(app.store.queued)")
            }
            Text(composer.deviceNote.isEmpty ? composer.deviceState.text : composer.deviceNote).foregroundStyle(.secondary)
            // The rule, in the same words as the README.
            Text(app.policy.cloudFallbackEnabled ? composer.kit.texts.cloudRule : composer.kit.texts.policyOff)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .onAppear { composer.refreshDeviceState() }
    }
}

/// This unit's recent alerts: Queued, Sent, Acknowledged HH:mm, each update below its alert,
/// and one action per alert: "Update".
struct SentList: View {
    @Environment(AppModel.self) private var app
    let onUpdate: (UnitAlert) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sent from this unit").font(.headline)
            if app.store.alerts.isEmpty {
                Text("Nothing sent yet.").foregroundStyle(.secondary)
            }
            // Re-evaluated every 30 s, so "Update" goes away when the stated arrival passes.
            TimelineView(.periodic(from: .now, by: 30)) { context in
            ForEach(app.store.alerts) { a in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(app.kit?.format.alertTypeLabel(a.alertType) ?? a.alertType) · \(time(a.writtenAt))")
                        Spacer()
                        Text(state(pending: a.pending, acknowledged: a.acknowledged, at: a.acknowledgedAt))
                            .fontWeight(.semibold)
                            .foregroundStyle(color(pending: a.pending, acknowledged: a.acknowledged))
                    }
                    ForEach(app.store.updates(for: a)) { u in
                        HStack {
                            Text("Update \(u.number) · \(time(u.writtenAt))").foregroundStyle(.secondary)
                            Spacer()
                            Text(u.pending || u.acknowledged
                                ? state(pending: u.pending, acknowledged: u.acknowledged, at: u.acknowledgedAt)
                                : "Update not yet acknowledged")
                                .fontWeight(.semibold)
                                .foregroundStyle(color(pending: u.pending, acknowledged: u.acknowledged))
                        }
                    }
                    if app.store.canUpdate(a, now: context.date) {
                        Button("Update") { onUpdate(a) }
                            .buttonStyle(.bordered)
                            .disabled(app.composer?.updating?.alertId == a.id)
                    }
                }
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.4)))
            }
            }
        }
        .font(.body)
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private func state(pending: Bool, acknowledged: Bool, at: Date?) -> String {
        if pending { return "Queued" }
        if acknowledged { return at.map { "Acknowledged \(time($0))" } ?? "Acknowledged" }
        return "Sent"
    }

    private func color(pending: Bool, acknowledged: Bool) -> Color {
        pending ? .warnOrange : (acknowledged ? .okGreen : .primary)
    }
}
