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
}

/// Writes alerts and watches this unit's alerts. Offline writes stay in Firestore's
/// local cache as pending writes until the network returns: that IS the queue.
@MainActor
@Observable
final class AlertStore {
    private(set) var alerts: [UnitAlert] = []
    /// Set when the server refuses a write, which may happen long after, once the signal returns.
    var rejection = ""
    var queued: Int { alerts.filter(\.pending).count }

    private let collection: String
    private var listener: ListenerRegistration?

    init(collection: String) {
        self.collection = collection
    }

    func watch(unitUid: String) {
        listener?.remove()
        listener = Firestore.firestore().collection(collection)
            .whereField("unitUid", isEqualTo: unitUid)
            .order(by: "writtenAt", descending: true)
            .limit(to: 20)
            .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                guard let snapshot else {
                    if let error { print("Alert listener failed: \(error)") }
                    return
                }
                let rows = snapshot.documents.map(Self.row)
                MainActor.assumeIsolated { self?.alerts = rows }
            }
    }

    func stop() {
        listener?.remove()
        listener = nil
        alerts = []
    }

    private nonisolated static func row(_ doc: QueryDocumentSnapshot) -> UnitAlert {
        let d = doc.data(with: .none)
        return UnitAlert(
            id: doc.documentID,
            alertType: d["alertType"] as? String ?? "other",
            writtenAt: (d["writtenAt"] as? Timestamp)?.dateValue() ?? Date(),
            pending: doc.metadata.hasPendingWrites,
            acknowledgedAt: (d["acknowledgedAt"] as? Timestamp)?.dateValue(),
            acknowledged: d["status"] as? String == "acknowledged"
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
    }

    /// Not awaited: offline, the completion only fires after the server confirms.
    func save(_ alert: NewAlert) {
        let eta = AlertTime.etaMinutes(from: alert.fields["eta"] ?? "")
        let data: [String: Any] = [
            "alertType": alert.alertType,
            "fields": alert.fields,
            "sourceText": alert.sourceText,
            "inferenceSource": alert.source.rawValue,
            "confirmedFlags": alert.confirmedFlags,
            "etaMinutes": eta.map { $0 as Any } ?? NSNull(),
            "unitId": alert.unitId,
            "unitUid": alert.unitUid,
            "platform": "ios",
            "writtenAt": Timestamp(date: Date()),
            "receivedAt": FieldValue.serverTimestamp(),
            "status": "sent",
            "acknowledgedAt": NSNull(),
        ]
        Firestore.firestore().collection(collection).addDocument(data: data) { [weak self] error in
            guard let error else { return }
            print("Alert write rejected by the server: \(error)")
            MainActor.assumeIsolated {
                self?.rejection = "An alert was not accepted by the server and was not sent. Write it again."
            }
        }
    }
}
