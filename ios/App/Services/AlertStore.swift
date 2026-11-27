import FirebaseFirestore
import Foundation
import HandoffCore
import Observation

/// One of this unit's alerts as Firestore reports it, including pending (queued) writes.
struct UnitAlert: Identifiable, Equatable {
    let id: String
    let alertType: String
    let writtenAt: Date
    let pending: Bool
    let acknowledgedAt: Date?
    let acknowledged: Bool
    let fields: AlertFields
    let sourceText: String
}

/// An update to one of this unit's alerts: its own document, linked by `alertId`. It holds the whole
/// alert after the update (`fields`) and only what she said this time (`sourceText`).
struct UnitUpdate: Identifiable, Equatable {
    let id: String
    let alertId: String
    let number: Int
    let writtenAt: Date
    let pending: Bool
    let acknowledgedAt: Date?
    let acknowledged: Bool
    let fields: AlertFields
    let sourceText: String
}

/// Writes alerts and updates and watches this unit's own. Offline writes stay in Firestore's
/// local cache as pending writes until the network returns: that IS the queue.
@MainActor
@Observable
final class AlertStore {
    private(set) var alerts: [UnitAlert] = []
    private(set) var updates: [UnitUpdate] = []
    /// Set when the server refuses a write, which may happen long after, once the signal returns.
    var rejection = ""
    /// Alerts and updates still waiting for the signal.
    var queued: Int { alerts.filter(\.pending).count + updates.filter(\.pending).count }

    private let collection: String
    private let updateCollection: String
    private var listeners: [ListenerRegistration] = []

    init(collection: String, updateCollection: String) {
        self.collection = collection
        self.updateCollection = updateCollection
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
                    MainActor.assumeIsolated { self?.alerts = rows }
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
                    MainActor.assumeIsolated { self?.updates = rows }
                },
        ]
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        alerts = []
        updates = []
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
            pending: doc.metadata.hasPendingWrites,
            acknowledgedAt: date(d["acknowledgedAt"]),
            acknowledged: d["status"] as? String == "acknowledged",
            fields: d["fields"] as? [String: String] ?? [:],
            sourceText: d["sourceText"] as? String ?? ""
        )
    }

    private nonisolated static func updateRow(_ doc: QueryDocumentSnapshot) -> UnitUpdate {
        let d = doc.data(with: .none)
        return UnitUpdate(
            id: doc.documentID,
            alertId: d["alertId"] as? String ?? "",
            number: d["number"] as? Int ?? 0,
            writtenAt: date(d["writtenAt"]) ?? Date(),
            pending: doc.metadata.hasPendingWrites,
            acknowledgedAt: date(d["acknowledgedAt"]),
            acknowledged: d["status"] as? String == "acknowledged",
            fields: d["fields"] as? [String: String] ?? [:],
            sourceText: d["sourceText"] as? String ?? ""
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
        write(collection, [
            "alertType": alert.alertType,
            "fields": alert.fields,
            "sourceText": alert.sourceText,
            "inferenceSource": alert.source.rawValue,
            "confirmedFlags": alert.confirmedFlags,
            "etaMinutes": eta.map { $0 as Any } ?? NSNull(),
            "unitId": alert.unitId,
            "unitUid": alert.unitUid,
            "platform": "ios",
        ].merging(alert.trace.isEmpty ? [:] : ["trace": alert.trace]) { a, _ in a }, what: "An alert")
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
        let a = update.alert
        write(updateCollection, [
            "alertId": update.alertId,
            "number": update.number,
            "alertType": a.alertType,
            "fields": a.fields,
            "sourceText": a.sourceText,
            "inferenceSource": a.source.rawValue,
            "confirmedFlags": a.confirmedFlags,
            "etaMinutes": update.etaMinutes.map { $0 as Any } ?? NSNull(),
            "unitId": a.unitId,
            "unitUid": a.unitUid,
            "platform": "ios",
        ].merging(a.trace.isEmpty ? [:] : ["trace": a.trace]) { x, _ in x }, what: "An update")
    }

    private func write(_ collection: String, _ data: [String: Any], what: String) {
        var data = data
        data["writtenAt"] = Timestamp(date: Date())
        data["receivedAt"] = FieldValue.serverTimestamp()
        data["status"] = "sent"
        data["acknowledgedAt"] = NSNull()
        Firestore.firestore().collection(collection).addDocument(data: data) { [weak self] error in
            guard let error else { return }
            print("\(what) write rejected by the server: \(error)")
            MainActor.assumeIsolated {
                self?.rejection = "\(what) was not accepted by the server and was not sent. Write it again."
            }
        }
    }
}
