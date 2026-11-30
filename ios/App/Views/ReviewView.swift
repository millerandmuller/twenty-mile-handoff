import HandoffCore
import SwiftUI

/// The draft beside what she said. Values that are not hers, and values of hers that are in no field,
/// are flagged and block sending until she removes, confirms or adds them.
struct ReviewView: View {
    @Environment(AppModel.self) private var app
    @Bindable var composer: ComposerModel
    @FocusState private var focused: String?
    @State private var rewriteConsent = false

    var body: some View {
        NavigationStack {
            if let draft = composer.draft {
                let flags = composer.unresolvedFlags(draft)
                let over = composer.limitViolations(draft)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Text("Check before sending").font(.headline)
                            Spacer()
                            SourceBadge(source: draft.source)
                        }
                        // Directly under the badge, so it is visible without scrolling.
                        if !draft.cloudError.isEmpty {
                            Text(draft.cloudError)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.flagRed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel("Cloud error: \(draft.cloudError)")
                        }
                        let trace = ModelTrace.text(draft.trace)
                        if draft.source != .manual, !trace.isEmpty {
                            Text(trace).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        if composer.canOfferRewrite(draft, online: app.connectivity.online, cloudPolicy: app.policy.cloudFallbackEnabled) {
                            Button { rewriteConsent = true } label: {
                                Text(composer.kit.texts.rewriteButton).frame(maxWidth: .infinity, minHeight: 50)
                            }
                            .buttonStyle(.bordered)
                        }
                        if composer.writingInCloud {
                            Text("Writing in the cloud").foregroundStyle(.secondary)
                        }
                        if !draft.message.isEmpty {
                            Text(draft.message).foregroundStyle(.secondary)
                        }
                        // An update typed by hand has no note: no empty "What you said" box.
                        if !draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { saidPanel(draft) }
                        if draft.update != nil { changesPanel(draft) }
                        ForEach(over, id: \.field) { v in limitRow(v) }
                        ForEach(flags, id: \.id) { flag in flagRow(flag) }
                        ForEach(composer.kit.format.fields) { f in
                            fieldRow(f, draft: draft,
                                     flagged: flags.contains { $0.field == f.key } || over.contains { $0.field == f.key })
                        }
                        Text("Field order: \(composer.kit.format.reference).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        // Right above the locked button: why the server would refuse this.
                        ForEach(over, id: \.field) { v in
                            Text(limitText(v)).fontWeight(.semibold).foregroundStyle(Color.flagRed)
                        }
                        Button {
                            focused = nil // the keyboard closes on send
                            composer.send(store: app.store, unitId: app.session.unitId, unitUid: app.session.uid ?? "")
                        } label: {
                            Text("Confirm and send").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 60)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!composer.canSend(draft))
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.immediately) // scrolling the alert closes the keyboard
                // With the keyboard open, the reason for the focused field's red frame sits right above the keyboard.
                .safeAreaInset(edge: .bottom) {
                    if let key = focused, let v = over.first(where: { $0.field == key }) {
                        pinned(limitText(v))
                    } else if let key = focused, let flag = flags.first(where: { $0.field == key }) {
                        pinnedFlag(flag)
                    }
                }
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
                .navigationTitle(draft.update.map { "Update \($0.number), \(composer.kit.format.alertTypeLabel(draft.alertType))" }
                    ?? composer.kit.format.alertTypeLabel(draft.alertType))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Discard") { composer.discard() }
                    }
                }
                .alert("Use the cloud?", isPresented: $rewriteConsent) {
                    Button("Use the cloud") { Task { await composer.rewriteInCloud() } }
                    Button("Keep the flags", role: .cancel) {}
                } message: {
                    Text(composer.kit.texts.rewriteConsent)
                }
            }
        }
    }

    private func saidPanel(_ draft: Draft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(draft.update == nil ? "What you said" : "What you said in this update").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(highlighted(composer.noteWords(draft, focused: focused)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// What the update changes in the alert: vital signs by label ("GCS 14 → 11"), and the other fields by name.
    private func changesPanel(_ draft: Draft) -> some View {
        let changed = composer.changedFields(draft)
        let base = draft.update?.base ?? [:]
        let vitals = composer.kit.updater
            .vitalChanges(before: base["vitalSigns"] ?? "", after: draft.fields["vitalSigns"] ?? "")
            .filter(\.changed).map(\.text)
        let others = composer.kit.format.fields
            .filter { changed.contains($0.key) && $0.key != "vitalSigns" }
            .map { "\($0.label): \(draft.fields[$0.key] ?? "")" }
        let eta = composer.kit.updater.etaChange(before: base["eta"] ?? "", after: draft.fields["eta"] ?? "").map { ["ETA \($0)"] } ?? []
        let rest = others.filter { !(changed.contains("eta") && !eta.isEmpty && $0.hasPrefix("ETA:")) }
        let lines = eta + vitals + rest + (changed.contains("vitalSigns") && vitals.isEmpty ? ["Vital signs: \(draft.fields["vitalSigns"] ?? "")"] : [])
        return VStack(alignment: .leading, spacing: 6) {
            Text("Changes in this update").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            if lines.isEmpty {
                Text("This update changes nothing in the alert.")
            }
            ForEach(lines, id: \.self) { Text($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func highlighted(_ words: [NoteWord]) -> AttributedString {
        var out = AttributedString()
        for w in words {
            var part = AttributedString(w.text)
            if w.used {
                part.backgroundColor = Color.usedMark
            }
            out.append(part)
        }
        return out
    }

    /// The flag's words; a flagged term is quoted as it stands in the field ("12-lead", not "ecg").
    private func flagMessage(_ flag: Flag) -> FlagMessage {
        let label = composer.kit.format.fields.first { $0.key == flag.field }?.label ?? ""
        let value = flag.field == Flag.noteField ? nil : composer.draft?.fields[flag.field]
        return composer.kit.checker.message(for: flag, fieldLabel: label, fieldValue: value)
    }

    private func pinnedFlag(_ flag: Flag) -> some View {
        let message = flagMessage(flag)
        return pinned("\(message.title) \(message.detail)")
    }

    private func limitText(_ v: LimitViolation) -> String {
        v.text(fieldLabel: composer.kit.format.fields.first { $0.key == v.field }?.label ?? "")
    }

    private func limitRow(_ v: LimitViolation) -> some View {
        Text(limitText(v))
            .foregroundStyle(Color.flagRed)
            .padding(12)
            .overlay(alignment: .leading) { Rectangle().fill(Color.flagRed).frame(width: 4) }
    }

    private func pinned(_ text: String) -> some View {
        Text(text)
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.flagRed)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(uiColor: .systemBackground))
            .overlay(alignment: .top) { Rectangle().fill(Color.flagRed).frame(height: 2) }
    }

    private func flagRow(_ flag: Flag) -> some View {
        let message = flagMessage(flag)
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(message.title) \(message.detail)")
                .foregroundStyle(Color.flagRed)
            HStack {
                if message.remove {
                    Button("Remove") { composer.remove(flag) }.buttonStyle(.bordered)
                }
                Button(message.confirm) { composer.confirm(flag) }.buttonStyle(.bordered)
            }
        }
        .padding(12)
        .overlay(alignment: .leading) { Rectangle().fill(Color.flagRed).frame(width: 4) }
    }

    private func fieldRow(_ f: AlertFormat.Field, draft: Draft, flagged: Bool) -> some View {
        let value = draft.fields[f.key] ?? composer.kit.format.notStated
        let text = Binding(
            get: { value == composer.kit.format.notStated ? "" : value },
            set: { composer.setField(f.key, $0) }
        )
        return VStack(alignment: .leading, spacing: 4) {
            Text(f.label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            TextField("Not stated", text: text, axis: .vertical)
                .focused($focused, equals: f.key)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(flagged ? Color.flagRed : Color.secondary.opacity(0.4), lineWidth: flagged ? 2 : 1))
        }
    }
}
