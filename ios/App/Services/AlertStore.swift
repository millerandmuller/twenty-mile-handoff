import FirebaseAuth
import FirebaseFirestore
import Foundation
import HandoffCore
import Observation

/// One of this unit's alerts as Firestore reports it, including pending (queued) writes.
struct UnitAlert: Identifiable, Equatable {
    let id: String
    let alertType: String
    let writtenAt: Date
    /// Server time; nil while the write is still queued on the phone.
    let receivedAt: Date?
    let pending: Bool
    let acknowledgedAt: Date?
    let acknowledged: Bool
    let fields: AlertFields
    let sourceText: String
    let etaMinutes: Int?
}

/// An update to one of this unit's alerts: its own document, linked by `alertId`. It holds the whole
/// alert after the update (`fields`) and only what she said this time (`sourceText`).
struct UnitUpdate: Identifiable, Equatable {
    let id: String
    let alertId: String
    let number: Int
    let writtenAt: Date
    let receivedAt: Date?
    let pending: Bool
    let acknowledgedAt: Date?
    let acknowledged: Bool
    let fields: AlertFields
    let sourceText: String
    /// The ETA stated in this update; nil when it left the ETA as it was.
    let etaMinutes: Int?
}

/// A write the server refused, shown until she dismisses it.
struct RefusedWrite: Identifiable, Equatable {
    /// The refused document's id.
    let id: String
    let text: String
    /// Debug builds only: the conditions it probably violated. Empty in release builds.
    let causes: [String]
}

/// Writes alerts and updates and watches this unit's own. Offline writes stay in Firestore's
/// local cache as pending writes until the network returns: that IS the queue.
@MainActor
@Observable
final class AlertStore {
    private(set) var alerts: [UnitAlert] = []
    private(set) var updates: [UnitUpdate] = []
    /// Writes the server refused, which may happen long after, once the signal returns. One entry each.
    private(set) var refusals: [RefusedWrite] = []
    private var refusedIds: Set<String> = []
    /// Alerts and updates still waiting for the signal.
    var queued: Int { alerts.filter(\.pending).count + updates.filter(\.pending).count }
    /// Goes up by one each time the board acknowledges an alert or update while the app watches (for the haptic tap).
    private(set) var acknowledgements = 0
    private var acknowledged: Set<String>?

    private func noteAcknowledgements() {
        let now = Set(alerts.filter(\.acknowledged).map(\.id) + updates.filter(\.acknowledged).map(\.id))
        // The first snapshot only records what was acknowledged before; it is not news.
        if let before = acknowledged, !now.subtracting(before).isEmpty { acknowledgements += 1 }
        acknowledged = (acknowledged ?? []).union(now)
    }

    private let collection: String
    private let updateCollection: String
    private var listeners: [ListenerRegistration] = []

    private let format: AlertFormat?

    init(collection: String, updateCollection: String, format: AlertFormat?) {
        self.collection = collection
        self.updateCollection = updateCollection
        self.format = format
    }

    func dismiss(_ refusal: RefusedWrite) {
        refusals.removeAll { $0.id == refusal.id }
    }

    func watch(unitUid: String) {
        listeners.forEach { $0.remove() }
        let db = Firestore.firestore()
        listeners = [
            db.collection(collection)
                .whereField("unitUid", isEqualTo: unitUid)
                .order(by: "writtenAt", descending: true)
                .limit(to: 20)
                .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                    guard let snapshot else {
                        if let error { print("Alert listener failed: \(error)") }
                        return
                    }
                    let rows = snapshot.documents.map(Self.alertRow)
                    MainActor.assumeIsolated {
                        self?.alerts = rows
                        self?.noteAcknowledgements()
                    }
                },
            // No order on the server: a filter on one field needs no composite index. Sorted here.
            db.collection(updateCollection)
                .whereField("unitUid", isEqualTo: unitUid)
                .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                    guard let snapshot else {
                        if let error { print("Update listener failed: \(error)") }
                        return
                    }
                    let rows = snapshot.documents.map(Self.updateRow).sorted { $0.number < $1.number }
                    MainActor.assumeIsolated {
                        self?.updates = rows
                        self?.noteAcknowledgements()
                    }
                },
        ]
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        alerts = []
        updates = []
        acknowledged = nil
        refusals = []
        refusedIds = []
    }

    /// "Update" is offered only while the stated arrival has not passed (shared rule, shared/eta-tests.json).
    func canUpdate(_ alert: UnitAlert, now: Date) -> Bool {
        AlertTime.canUpdate(
            alertWrittenAt: alert.writtenAt, alertEta: alert.etaMinutes,
            updates: updates(for: alert).map { (writtenAt: $0.writtenAt, etaMinutes: $0.etaMinutes) }, now: now
        )
    }

    /// The ride as one line for an alert: only stored times, plus now (shared rule, shared/ride-tests.json).
    func ride(_ alert: UnitAlert, now: Date) -> RideLine.Ride? {
        let ups = updates(for: alert)
        let items = [RideLine.Item(item: "Alert", writtenAt: alert.writtenAt, receivedAt: alert.receivedAt, acknowledgedAt: alert.acknowledgedAt)]
            + ups.map { RideLine.Item(item: "Update \($0.number)", writtenAt: $0.writtenAt, receivedAt: $0.receivedAt, acknowledgedAt: $0.acknowledgedAt) }
        let arrival = AlertTime.currentArrival(
            alertWrittenAt: alert.writtenAt, alertEta: alert.etaMinutes,
            updates: ups.map { (writtenAt: $0.writtenAt, etaMinutes: $0.etaMinutes) }
        )
        return RideLine.ride(items, arrival: arrival, now: now)
    }

    /// The updates to one alert, in order.
    func updates(for alert: UnitAlert) -> [UnitUpdate] {
        updates.filter { $0.alertId == alert.id }
    }

    /// The alert as it stands after its latest update.
    func current(_ alert: UnitAlert) -> AlertFields {
        updates(for: alert).last?.fields ?? alert.fields
    }

    /// Everything she said for this alert so far, oldest first.
    func notes(_ alert: UnitAlert) -> [String] {
        [alert.sourceText] + updates(for: alert).map(\.sourceText)
    }

    private nonisolated static func date(_ value: Any?) -> Date? { (value as? Timestamp)?.dateValue() }

    private nonisolated static func alertRow(_ doc: QueryDocumentSnapshot) -> UnitAlert {
        let d = doc.data(with: .none)
        return UnitAlert(
            id: doc.documentID,
            alertType: d["alertType"] as? String ?? "other",
            writtenAt: date(d["writtenAt"]) ?? Date(),
            receivedAt: date(d["receivedAt"]),
            pending: doc.metadata.hasPendingWrites,
            acknowledgedAt: date(d["acknowledgedAt"]),
            acknowledged: d["status"] as? String == "acknowledged",
            fields: d["fields"] as? [String: String] ?? [:],
            sourceText: d["sourceText"] as? String ?? "",
            etaMinutes: d["etaMinutes"] as? Int
        )
    }

    private nonisolated static func updateRow(_ doc: QueryDocumentSnapshot) -> UnitUpdate {
        let d = doc.data(with: .none)
        return UnitUpdate(
            id: doc.documentID,
            alertId: d["alertId"] as? String ?? "",
            number: d["number"] as? Int ?? 0,
            writtenAt: date(d["writtenAt"]) ?? Date(),
            receivedAt: date(d["receivedAt"]),
            pending: doc.metadata.hasPendingWrites,
            acknowledgedAt: date(d["acknowledgedAt"]),
            acknowledged: d["status"] as? String == "acknowledged",
            fields: d["fields"] as? [String: String] ?? [:],
            sourceText: d["sourceText"] as? String ?? "",
            etaMinutes: d["etaMinutes"] as? Int
        )
    }

    struct NewAlert {
        let alertType: String
        let fields: AlertFields
        let sourceText: String
        let source: AlertWriter.Source
        let confirmedFlags: [String]
        let unitId: String
        let unitUid: String
        /// The measured trace line, "On device 2.4 s, 2 flags. Cloud 1.1 s, 0 flags."; empty when typed by hand.
        var trace: String = ""
    }

    /// Not awaited: offline, the completion only fires after the server confirms.
    func save(_ alert: NewAlert) {
        let eta = AlertTime.etaMinutes(from: alert.fields["eta"] ?? "")
        write(Attempt(kind: .alert, alert: alert, alertId: nil, number: nil, etaMinutes: eta))
    }

    struct NewUpdate {
        let alertId: String
        let number: Int
        let alert: NewAlert
        /// The ETA she stated in this update; nil keeps the countdown where it is.
        let etaMinutes: Int?
    }

    /// An update is its own document, linked to the alert; the board composes the card.
    func save(_ update: NewUpdate) {
        write(Attempt(kind: .update, alert: update.alert, alertId: update.alertId, number: update.number, etaMinutes: update.etaMinutes))
    }

    /// One write as the app sends it; kept until the server answers, to say what was refused.
    private struct Attempt {
        let kind: RejectedKind
        let alert: NewAlert
        /// Updates only: the alert it belongs to, and its number.
        let alertId: String?
        let number: Int?
        let etaMinutes: Int?
    }

    private func write(_ attempt: Attempt) {
        let a = attempt.alert
        let written = Date()
        var data: [String: Any] = [
            "alertType": a.alertType,
            "fields": a.fields,
            "sourceText": a.sourceText,
            "inferenceSource": a.source.rawValue,
            "confirmedFlags": a.confirmedFlags,
            "etaMinutes": attempt.etaMinutes.map { $0 as Any } ?? NSNull(),
            "unitId": a.unitId,
            "unitUid": a.unitUid,
            "platform": "ios",
            "writtenAt": Timestamp(date: written),
            "receivedAt": FieldValue.serverTimestamp(),
            "status": "sent",
            "acknowledgedAt": NSNull(),
        ]
        if !a.trace.isEmpty { data["trace"] = a.trace }
        if let alertId = attempt.alertId { data["alertId"] = alertId }
        if let number = attempt.number { data["number"] = number }
        let document = Firestore.firestore()
            .collection(attempt.kind == .alert ? collection : updateCollection).document()
        let documentId = document.documentID
        document.setData(data) { [weak self] error in
            guard let error else { return }
            let e = error as NSError
            let code = Rejection.errorName(domain: e.domain, code: e.code)
            print("Write of kind \(attempt.kind.rawValue) rejected by the server: \(code)")
            MainActor.assumeIsolated {
                self?.refused(attempt, documentId: documentId, written: written, code: code)
            }
        }
    }

    private func refused(_ attempt: Attempt, documentId: String, written: Date, code: String) {
        let now = Date()
        let a = attempt.alert
        refusedIds.insert(documentId)
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        let type = format?.alertTypeLabel(a.alertType) ?? a.alertType
        let text = Rejection.text(kind: attempt.kind, type: type, number: attempt.number,
                                  written: time(written), refused: time(now), code: code)
        var causes: [String] = []
        #if DEBUG
            if let format {
                let linked: LinkedAlert? = attempt.alertId.map { id in
                    if refusedIds.contains(id) { return .rejected }
                    guard let alert = alerts.first(where: { $0.id == id }) else { return .missing }
                    return alert.pending ? .queued : .listed
                }
                let unitMatches = Auth.auth().currentUser?.uid == a.unitUid
                causes = Rejection.likelyCauses(.init(
                    code: code, fields: a.fields, note: a.sourceText, trace: a.trace.isEmpty ? nil : a.trace,
                    number: attempt.number, etaMinutes: attempt.etaMinutes, ageSeconds: now.timeIntervalSince(written),
                    unitMatches: unitMatches, linkedAlert: linked
                ), format: format)
                RejectedWriteLog.append(RejectedWriteRecord(
                    kind: attempt.kind, documentId: documentId, alertId: attempt.alertId, number: attempt.number,
                    alertType: a.alertType, fields: a.fields, sourceText: a.sourceText, inferenceSource: a.source.rawValue,
                    confirmedFlags: a.confirmedFlags, etaMinutes: attempt.etaMinutes, unitId: a.unitId,
                    trace: a.trace.isEmpty ? nil : a.trace, writtenAt: written, refusedAt: now, errorCode: code,
                    unitMatches: unitMatches, linkedAlert: linked, likelyCauses: causes
                ))
            }
        #endif
        refusals.append(RefusedWrite(id: documentId, text: text, causes: causes))
    }
}

#if DEBUG
    /// Debug builds only: the last refused writes, in Documents/rejected-writes.json of the app's container.
    /// What a record can hold is listed in RejectedWriteRecord (no user id, no token, no credential).
    enum RejectedWriteLog {
        private static let keep = 20

        static func append(_ record: RejectedWriteRecord) {
            do {
                let folder = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let file = folder.appendingPathComponent("rejected-writes.json")
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let before = (try? decoder.decode([RejectedWriteRecord].self, from: Data(contentsOf: file))) ?? []
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(Array((before + [record]).suffix(keep))).write(to: file, options: .atomic)
            } catch {
                print("The refused write could not be saved: \(error)")
            }
        }
    }
#endif
