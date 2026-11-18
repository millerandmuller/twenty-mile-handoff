import Foundation
import HandoffCore
import Observation

/// The draft the medic reviews before sending.
struct Draft {
    var alertType: String
    var note: String
    var fields: AlertFields
    var source: AlertWriter.Source
    var confirmed: Set<String> = []
    var message: String = ""
}

/// Composer decisions, kept out of the views. Same order as the Chrome composer:
/// on-device first; the cloud only after consent and only if policy allows; otherwise typed by hand.
@MainActor
@Observable
final class ComposerModel {
    var alertType = "stroke"
    var note = ""
    var draft: Draft?
    var error = ""
    private(set) var writing = false
    private(set) var deviceState = AlertWriter.deviceState()
    var consentPending = false

    let kit: AlertKit
    private let writer: AlertWriter
    private var consentContinuation: CheckedContinuation<Bool, Never>?

    static let manualMessage = "Type the alert in the fields; it will be sent as typed."
    static let consentMessage = "No on-device model is available. Use the cloud for this alert? No name or birth date is collected."

    init(kit: AlertKit) {
        self.kit = kit
        writer = AlertWriter(cloudModel: kit.cloudModel)
    }

    func refreshDeviceState() {
        deviceState = AlertWriter.deviceState()
    }

    func useScenario(_ s: AlertKit.Scenario) {
        alertType = s.alertType
        note = s.note
    }

    // MARK: writing

    func write(online: Bool, cloudPolicy: Bool) async {
        error = ""
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { error = "Say or type the findings first."; return }
        guard !PromptBuilder.noteTooLong(text) else { error = "Shorten the note."; return }
        let prompt = kit.prompts.build(alertType: alertType, note: text)
        writing = true
        defer { writing = false }
        refreshDeviceState()

        if deviceState == .available {
            do {
                return startReview(try await writer.write(prompt: prompt, cloudAllowed: false))
            } catch {
                print("On-device inference failed, offering the fallback: \(error)")
            }
        }
        guard cloudPolicy else { return startManual("Cloud fallback off by policy. " + Self.manualMessage) }
        guard online else { return startManual(Self.manualMessage) }
        guard await askConsent() else { return startManual(Self.manualMessage) }
        do {
            startReview(try await writer.write(prompt: prompt, cloudAllowed: true))
        } catch {
            startManual("The alert could not be written. " + Self.manualMessage)
        }
    }

    private func askConsent() async -> Bool {
        await withCheckedContinuation { c in
            consentContinuation = c
            consentPending = true
        }
    }

    func answerConsent(_ yes: Bool) {
        consentPending = false
        consentContinuation?.resume(returning: yes)
        consentContinuation = nil
    }

    private func startReview(_ g: AlertWriter.Generation) {
        draft = Draft(alertType: alertType, note: note, fields: kit.parser.parse(g.text), source: g.source)
    }

    private func startManual(_ message: String) {
        var fields = kit.format.emptyFields()
        fields["alert"] = kit.format.alertTypeLabel(alertType)
        draft = Draft(alertType: alertType, note: note, fields: fields, source: .manual, message: message)
    }

    // MARK: review

    func unresolvedFlags(_ d: Draft) -> [Flag] {
        guard d.source != .manual else { return [] }
        let source = Checker.sourceText(alertTypeLabel: kit.format.alertTypeLabel(d.alertType), note: d.note)
        return kit.checker.check(d.fields, format: kit.format, source: source).filter { !d.confirmed.contains($0.id) }
    }

    func remove(_ flag: Flag) {
        guard var d = draft else { return }
        d.fields[flag.field] = kit.editor.removeFlagged(d.fields[flag.field] ?? "", flaggedText: flag.text)
        draft = d
    }

    func confirm(_ flag: Flag) {
        draft?.confirmed.insert(flag.id)
    }

    func setField(_ key: String, _ value: String) {
        draft?.fields[key] = value.trimmingCharacters(in: .whitespaces).isEmpty ? kit.format.notStated : value
    }

    func noteWords(_ d: Draft) -> [NoteWord] {
        kit.editor.markUsedWords(d.note, usedTokens: kit.checker.usedSourceTokens(d.fields))
    }

    func send(store: AlertStore, unitId: String, unitUid: String) {
        guard let d = draft, unresolvedFlags(d).isEmpty else { return }
        store.save(.init(
            alertType: d.alertType, fields: d.fields, sourceText: d.note, source: d.source,
            confirmedFlags: Array(d.confirmed).sorted(), unitId: unitId, unitUid: unitUid
        ))
        draft = nil
        note = ""
    }

    func discard() {
        draft = nil
    }
}
