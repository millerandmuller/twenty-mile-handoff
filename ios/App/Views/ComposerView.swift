import SwiftUI

/// One screen for the medic: status, alert type, the note (dictated or typed), "Write alert".
struct ComposerView: View {
    @Environment(AppModel.self) private var app
    @Bindable var composer: ComposerModel

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StatusHeader(composer: composer)
                    alertTypePicker
                    noteEditor
                    scenarioMenu
                    writeButton
                    if !composer.error.isEmpty {
                        Text(composer.error).foregroundStyle(.red)
                    }
                    if !app.store.rejection.isEmpty {
                        Text(app.store.rejection).foregroundStyle(.red)
                    }
                    SentList()
                }
                .padding(16)
            }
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

    private var scenarioMenu: some View {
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
            Task { await composer.write(online: app.connectivity.online, cloudPolicy: app.policy.cloudFallbackEnabled) }
        } label: {
            Text(composer.writing ? "Writing on device" : "Write alert")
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
                    .foregroundStyle(app.connectivity.online ? .green : .orange)
                Spacer()
                Text("Queued: \(app.store.queued)")
                    .font(.title2.bold().monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.default, value: app.store.queued)
                    .accessibilityLabel("Queued alerts: \(app.store.queued)")
            }
            Text(composer.deviceNote.isEmpty ? composer.deviceState.text : composer.deviceNote).foregroundStyle(.secondary)
            Text(app.policy.cloudFallbackEnabled ? "Cloud fallback asks first" : "Cloud fallback off by policy")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .onAppear { composer.refreshDeviceState() }
    }
}

/// This unit's recent alerts: Queued, Sent, Acknowledged HH:mm.
struct SentList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sent from this unit").font(.headline)
            if app.store.alerts.isEmpty {
                Text("Nothing sent yet.").foregroundStyle(.secondary)
            }
            ForEach(app.store.alerts) { a in
                HStack {
                    Text("\(app.kit?.format.alertTypeLabel(a.alertType) ?? a.alertType) · \(a.writtenAt.formatted(date: .omitted, time: .shortened))")
                    Spacer()
                    Text(state(a)).fontWeight(.semibold).foregroundStyle(color(a))
                }
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.4)))
            }
        }
        .font(.body)
    }

    private func state(_ a: UnitAlert) -> String {
        if a.pending { return "Queued" }
        if a.acknowledged {
            return a.acknowledgedAt.map { "Acknowledged \($0.formatted(date: .omitted, time: .shortened))" } ?? "Acknowledged"
        }
        return "Sent"
    }

    private func color(_ a: UnitAlert) -> Color {
        a.pending ? .orange : (a.acknowledged ? .green : .primary)
    }
}
