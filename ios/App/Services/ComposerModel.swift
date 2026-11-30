import Foundation
import HandoffCore
import Observation

/// The alert an update is for: what it says now and everything she said for it so far.
struct UpdateTarget: Equatable {
    let alertId: String
    let alertType: String
    let writtenAt: Date
    /// The first alert is 1; its first update is 2.
    let number: Int
    let base: AlertFields
    let notes: [String]
}

/// The draft the medic reviews before sending. For an update, `fields` is the whole alert after
/// the update and `note` is only what she said this time.
struct Draft {
    var alertType: String
    var note: String
    var fields: AlertFields
    var source: AlertWriter.Source
    var confirmed: Set<String> = []
    var message: String = ""
    var update: UpdateTarget? = nil
    /// Each model run for this draft, measured: where, how long, how many flags.
    var trace: [ModelTrace.Step] = []
    /// Why the cloud did not write this draft; shown in red under the badge. Set once, then no second offer.
    var cloudError: String = ""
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
    /// True while a cloud call runs, so no label says "on device" then.
    private(set) var writingInCloud = false
    private(set) var deviceState = AlertWriter.deviceState()
    var consentPending = false
    /// Set while she writes an update to a sent or queued alert.
    private(set) var updating: UpdateTarget?

    let kit: AlertKit
    private let writer: AlertWriter
    private var consentContinuation: CheckedContinuation<Bool, Never>?

    static let manualMessage = "Type the alert in the fields; it will be sent as typed."
    static let noUsableAlert = "The model returned no usable alert. " + manualMessage
    /// A model that does not answer is treated as unavailable; the medic is never left waiting.
    static let writeTimeout: Duration = .seconds(30)
    private(set) var deviceNote = ""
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

    // MARK: update

    static let updateManualMessage = "Type the changed values into the fields; the update will say \"Typed by medic\"."

    func startUpdate(_ alert: UnitAlert, store: AlertStore) {
        updating = UpdateTarget(
            alertId: alert.id, alertType: alert.alertType, writtenAt: alert.writtenAt,
            number: store.updates(for: alert).count + 2, base: store.current(alert), notes: store.notes(alert)
        )
        alertType = alert.alertType
        note = ""
        error = ""
    }

    /// "Type it myself": the review opens with the alert as it stands, no model runs; the update says "Typed by medic".
    func typeUpdateMyself() {
        guard updating != nil, !writing else { return }
        error = ""
        startManual(Self.manualMessage)
    }

    func cancelUpdate() {
        updating = nil
        note = ""
        error = ""
    }

    /// Curated updates offered while updating this alert's scenario (matched by its first note).
    func curatedUpdates() -> [AlertKit.ScenarioUpdate] {
        guard let u = updating else { return [] }
        return kit.scenarios.filter { u.notes.first == $0.note }.flatMap { $0.updates ?? [] }
    }

    // MARK: writing

    func write(online: Bool, cloudPolicy: Bool) async {
        error = ""
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { error = updating == nil ? "Say or type the findings first." : "Say or type what changed first."; return }
        guard !PromptBuilder.noteTooLong(text) else { error = "Shorten the note."; return }
        let prompt = kit.prompts.build(alertType: alertType, note: text)
        writing = true
        defer { writing = false }
        refreshDeviceState()

        deviceNote = ""
        if deviceState == .available {
            do {
                let writer = self.writer
                let started = Date()
                let g = try await withTimeout { try await writer.write(prompt: prompt, cloudAllowed: false) }
                return startReview(g, ms: Self.ms(since: started))
            } catch {
                print("On-device inference failed, offering the fallback: \(error)")
                deviceNote = "The on-device model did not answer for this alert"
            }
        }
        guard cloudPolicy else { return startManual("Cloud fallback off by policy. " + Self.manualMessage) }
        guard online else { return startManual(Self.manualMessage) }
        guard await askConsent() else { return startManual(Self.manualMessage) }
        writingInCloud = true
        defer { writingInCloud = false }
        do {
            let writer = self.writer
            let started = Date()
            let g = try await withTimeout { try await writer.write(prompt: prompt, cloudAllowed: true) }
            startReview(g, ms: Self.ms(since: started))
        } catch {
            let why = switch ModelTrace.cloudErrorKind(String(describing: error)) {
            case "quota": "The cloud is not available right now. "
            case "refused": "The cloud refused this device (App Check). "
            default: "The alert could not be written. "
            }
            startManual(why + Self.manualMessage)
        }
    }

    private static func ms(since start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

    // MARK: rewrite in the cloud

    /// The offer: only for an on-device draft the check flags, only with signal, only if policy allows, once per draft.
    func canOfferRewrite(_ d: Draft, online: Bool, cloudPolicy: Bool) -> Bool {
        d.source == .onDevice && online && cloudPolicy && !writing
            && d.cloudError.isEmpty
            // The model's own draft was flagged; values she typed in herself do not bring the offer.
            && d.trace.contains { $0.source == AlertWriter.Source.onDevice.rawValue && $0.flags > 0 }
            && !unresolvedFlags(d).isEmpty && !d.trace.contains { $0.source == AlertWriter.Source.inCloud.rawValue }
    }

    /// After her consent: the same prompt and note go to the cloud model alone. The answer goes through the
    /// same check. If the cloud refuses or fails, the on-device draft and its flags stay and she resolves them.
    func rewriteInCloud() async {
        guard let d = draft, d.source == .onDevice else { return }
        let prompt = kit.prompts.build(alertType: d.alertType, note: d.note.trimmingCharacters(in: .whitespacesAndNewlines))
        writing = true
        writingInCloud = true
        defer {
            writing = false
            writingInCloud = false
        }
        let started = Date()
        do {
            let writer = self.writer
            let (g, _) = try await withTimeout { try await writer.writeInCloud(prompt: prompt) }
            let ms = Self.ms(since: started)
            var fields = kit.parser.parse(g.text)
            guard kit.format.hasContent(fields) else {
                draft?.cloudError = kit.texts.cloudFailed
                return
            }
            if let u = d.update { fields = kit.updater.merge(u.base, fields) }
            fields["alert"] = kit.format.alertTypeLabel(d.alertType)
            var next = Draft(alertType: d.alertType, note: d.note, fields: fields, source: g.source, update: d.update)
            next.trace = d.trace + [ModelTrace.Step(source: g.source.rawValue, ms: ms, flags: unresolvedFlags(next).count)]
            draft = next
        } catch {
            print("Cloud rewrite failed: \(error)")
            draft?.cloudError = switch ModelTrace.cloudErrorKind(String(describing: error)) {
            case "quota": kit.texts.cloudUnavailable
            case "refused": kit.texts.cloudRefused
            default: kit.texts.cloudFailed
            }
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

    private func startReview(_ g: AlertWriter.Generation, ms: Int) {
        var fields = kit.parser.parse(g.text)
        guard kit.format.hasContent(fields) else { return startManual(Self.noUsableAlert) }
        // An update: the model wrote only what changed into the ten lines; the code merges it.
        if let u = updating { fields = kit.updater.merge(u.base, fields) }
        // The medic picked the type; the model does not get to rename it.
        fields["alert"] = kit.format.alertTypeLabel(alertType)
        var d = Draft(alertType: alertType, note: note, fields: fields, source: g.source, update: updating)
        d.trace = [ModelTrace.Step(source: g.source.rawValue, ms: ms, flags: unresolvedFlags(d).count)]
        draft = d
    }

    struct TimeoutError: Error {}

    /// Resumes with whichever comes first, the answer or the timeout. Does not wait for the
    /// model call to honour cancellation (a task group would).
    private nonisolated func withTimeout<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let gate = OnceGate<T>()
        return try await withCheckedThrowingContinuation { continuation in
            gate.set(continuation)
            let worker = Task { gate.finish(with: await Result(catching: work)) }
            Task {
                try? await Task.sleep(for: ComposerModel.writeTimeout)
                worker.cancel()
                gate.finish(with: .failure(TimeoutError()))
            }
        }
    }

    private func startManual(_ message: String) {
        // An update typed by hand starts from the alert as it stands; she changes the values.
        var fields = updating?.base ?? kit.format.emptyFields()
        fields["alert"] = kit.format.alertTypeLabel(alertType)
        let text = updating == nil ? message : message.replacingOccurrences(of: Self.manualMessage, with: Self.updateManualMessage)
        draft = Draft(alertType: alertType, note: note, fields: fields, source: .manual, message: text, update: updating)
    }

    // MARK: review

    func unresolvedFlags(_ d: Draft) -> [Flag] {
        guard d.source != .manual else { return [] }
        let label = kit.format.alertTypeLabel(d.alertType)
        let flags = d.update.map { u in
            // Both of her notes together: nothing in the alert that she never said, nothing of the update left out.
            kit.updater.check(d.fields, alertTypeLabel: label, earlierNotes: u.notes, updateNote: d.note)
        } ?? kit.checker.checkDraft(d.fields, format: kit.format, alertTypeLabel: label, note: d.note)
        return flags.filter { !d.confirmed.contains($0.id) }
    }

    /// The fields an update changes; an update that changes nothing is not sent.
    func changedFields(_ d: Draft) -> [String] {
        guard let u = d.update else { return [] }
        return kit.updater.changedFields(u.base, d.fields)
    }

    func remove(_ flag: Flag) {
        guard var d = draft, flag.field != Flag.noteField else { return }
        d.fields[flag.field] = kit.editor.removeFlagged(d.fields[flag.field] ?? "", flaggedText: flag.text)
        draft = d
    }

    func confirm(_ flag: Flag) {
        draft?.confirmed.insert(flag.id)
    }

    /// The rules cap each field at 500 characters; typing stays safely below.
    static let maxFieldCharacters = 450

    func setField(_ key: String, _ value: String) {
        let previous = draft?.fields[key] ?? kit.format.notStated
        let capped = SendLimits.typed(
            value, over: previous == kit.format.notStated ? "" : previous, cap: Self.maxFieldCharacters)
        draft?.fields[key] = capped.trimmingCharacters(in: .whitespaces).isEmpty ? kit.format.notStated : capped
    }

    /// With a field focused, only that field's words are marked in the note.
    func noteWords(_ d: Draft, focused: String?) -> [NoteWord] {
        let fields = focused.map { [$0: d.fields[$0] ?? kit.format.notStated] } ?? d.fields
        return kit.editor.markUsedWords(d.note, usedTokens: kit.checker.usedSourceTokens(fields))
    }

    /// Fields or a note longer than the server accepts. Not a flag: it cannot be confirmed, only shortened.
    func limitViolations(_ d: Draft) -> [LimitViolation] {
        SendLimits.violations(d.fields, format: kit.format, note: d.note)
    }

    func canSend(_ d: Draft) -> Bool {
        unresolvedFlags(d).isEmpty && limitViolations(d).isEmpty && kit.format.hasContent(d.fields)
            && (d.update == nil || !changedFields(d).isEmpty)
    }

    func send(store: AlertStore, unitId: String, unitUid: String) {
        guard let d = draft, canSend(d) else { return }
        let alert = AlertStore.NewAlert(
            alertType: d.alertType, fields: d.fields, sourceText: d.note, source: d.source,
            confirmedFlags: Array(d.confirmed).sorted(), unitId: unitId, unitUid: unitUid,
            trace: d.source == .manual ? "" : ModelTrace.text(d.trace)
        )
        if let u = d.update {
            // The countdown moves only if this update states a new ETA.
            let eta = changedFields(d).contains("eta") ? AlertTime.etaMinutes(from: d.fields["eta"] ?? "") : nil
            store.save(AlertStore.NewUpdate(alertId: u.alertId, number: u.number, alert: alert, etaMinutes: eta))
            updating = nil
        } else {
            store.save(alert)
        }
        draft = nil
        note = ""
    }

    func discard() {
        draft = nil
    }
}

/// Resumes a continuation exactly once, from whichever side finishes first.
final class OnceGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var pending: Result<T, Error>?

    func set(_ c: CheckedContinuation<T, Error>) {
        lock.lock()
        if let pending { lock.unlock(); c.resume(with: pending); return }
        continuation = c
        lock.unlock()
    }

    func finish(with result: Result<T, Error>) {
        lock.lock()
        guard let c = continuation else {
            if pending == nil { pending = result }
            lock.unlock()
            return
        }
        continuation = nil
        pending = result // later calls become no-ops
        lock.unlock()
        c.resume(with: result)
    }
}

private extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
