import SwiftUI
import HandoffCore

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
                    ForEach(app.store.refusals) { r in refusalRow(r) }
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

    /// One refused write, until she dismisses it. The likely causes are filled in debug builds only.
    private func refusalRow(_ r: RefusedWrite) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(r.text).foregroundStyle(Color.flagRed)
            ForEach(r.causes, id: \.self) { Text("Likely: \($0)").font(.footnote).foregroundStyle(.secondary) }
            Button("Dismiss") { app.store.dismiss(r) }.buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(Color.flagRed).frame(width: 4) }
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
            TimelineView(.periodic(from: .now, by: 15)) { context in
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
                    if let ride = app.store.ride(a, now: context.date) {
                        RideLineView(ride: ride)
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

/// The ride as one thin line, the same as on the board: written, the hatched stretch until the
/// server received it, received, acknowledged, each update, and now moving toward the arrival.
/// Every mark comes from a stored field; the label says "not sent", never "no signal".
struct RideLineView: View {
    let ride: RideLine.Ride

    private let track: CGFloat = 20
    private let row: CGFloat = 15

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 12
            VStack(alignment: .leading, spacing: 2) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: w, height: 2)
                    ForEach(Array(ride.stretches.enumerated()), id: \.offset) { _, s in
                        if s.hatched {
                            Hatch().frame(width: max(2, (s.to - s.from) * w), height: 10).offset(x: s.from * w)
                        }
                    }
                    if let arrival = ride.arrival, arrival < ride.end {
                        Rectangle().fill(Color.secondary).frame(width: 2, height: track - 4).offset(x: ride.position(of: arrival) * w - 1)
                    }
                    ForEach(Array(ride.marks.enumerated()), id: \.offset) { _, m in
                        dot(m).offset(x: m.pos * w - 5)
                    }
                    if let now = ride.now {
                        Capsule().fill(Color.cloudBlue).frame(width: 3, height: track).offset(x: now * w - 1.5)
                    }
                }
                .frame(width: w, height: track, alignment: .leading)
                ForEach(Array(ride.stretches.enumerated()), id: \.offset) { _, s in
                    label(s, width: w).frame(width: w, height: row)
                }
                HStack {
                    Text(time(ride.start))
                    Spacer()
                    Text(ride.arrival.map { "arrival \(time($0))" } ?? "ETA not stated")
                }
                .frame(width: w, height: row)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
        }
        .frame(height: track + 2 + CGFloat(ride.stretches.count + 1) * (row + 2))
        .font(.caption2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder private func dot(_ m: RideLine.Mark) -> some View {
        let color: Color = m.kind == .acknowledged ? .okGreen : .primary
        let fill: Color = m.kind == .written ? Color(.systemBackground) : color
        if m.item == "Alert" {
            Circle().fill(fill).overlay(Circle().stroke(color, lineWidth: 2)).frame(width: 10, height: 10)
        } else {
            Rectangle().fill(fill).overlay(Rectangle().stroke(color, lineWidth: 2))
                .frame(width: 8, height: 8).rotationEffect(.degrees(45)).frame(width: 10, height: 10)
        }
    }

    /// Left-anchored in the first half, right-anchored in the second, so a label never runs off the line.
    @ViewBuilder private func label(_ s: RideLine.Stretch, width w: CGFloat) -> some View {
        let text = Text(ride.stretches.count > 1 ? "\(s.item): \(s.label)" : s.label)
            .fontWeight(s.hatched ? .semibold : .regular)
            .foregroundStyle(s.hatched ? Color.warnOrange : Color.secondary)
            .lineLimit(1)
            .fixedSize()
        if s.from <= 0.5 {
            HStack(spacing: 0) { text; Spacer(minLength: 0) }.padding(.leading, s.from * w)
        } else {
            HStack(spacing: 0) { Spacer(minLength: 0); text }.padding(.trailing, (1 - s.to) * w)
        }
    }

    private var spoken: String {
        var parts: [String] = []
        for s in ride.stretches {
            var p = ["\(s.item) written \(time(ride.marks.first { $0.item == s.item && $0.kind == .written }!.at))", s.label]
            if let r = ride.marks.first(where: { $0.item == s.item && $0.kind == .received }) { p.append("received \(time(r.at))") }
            if let a = ride.marks.first(where: { $0.item == s.item && $0.kind == .acknowledged }) { p.append("acknowledged \(time(a.at))") }
            parts.append(p.joined(separator: ", "))
        }
        if let arrival = ride.arrival { parts.append("Arrival \(time(arrival))") }
        return parts.joined(separator: ". ")
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}

/// Diagonal stripes between two thin lines: the stretch between writing and the server receiving it.
private struct Hatch: View {
    var body: some View {
        Canvas { ctx, size in
            var stripes = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            ctx.clip(to: Path(CGRect(origin: .zero, size: size)))
            ctx.stroke(stripes, with: .color(.warnOrange), lineWidth: 1.5)
            var edges = Path()
            edges.addRect(CGRect(x: 0, y: 0, width: size.width, height: 1))
            edges.addRect(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1))
            ctx.fill(edges, with: .color(.warnOrange))
        }
    }
}
