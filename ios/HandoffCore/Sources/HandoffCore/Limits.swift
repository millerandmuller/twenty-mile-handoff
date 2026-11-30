import Foundation

/// A field or the note that is longer than the Firestore rules accept.
public struct LimitViolation: Equatable, Sendable {
    /// A field key, or "note".
    public let field: String
    public let length: Int
    public let max: Int

    public init(field: String, length: Int, max: Int) {
        self.field = field
        self.length = length
        self.max = max
    }

    public func text(fieldLabel: String) -> String {
        field == "note"
            ? "Your note has \(length) characters; the server accepts \(max). Discard this draft and write a shorter note."
            : "\(fieldLabel) has \(length) characters; the server accepts \(max). Shorten it."
    }
}

/// The length limits of firestore.rules, checked before sending. Pure; mirrors web/src/core/limits.ts.
/// Vectors: shared/limit-tests.json.
public enum SendLimits {
    /// The rules' size() limits. Lengths count UTF-16 units, as the rules emulator does.
    public static let fieldMax = 500
    public static let noteMax = 4000

    /// The fields and the note that the server would refuse, fields in protocol order.
    public static func violations(_ fields: AlertFields, format: AlertFormat, note: String) -> [LimitViolation] {
        var all = format.fields.map { LimitViolation(field: $0.key, length: fields[$0.key]?.utf16.count ?? 0, max: fieldMax) }
        all.append(LimitViolation(field: "note", length: note.utf16.count, max: noteMax))
        return all.filter { $0.length > $0.max }
    }

    /// What a field holds after she typed in it. Typing stops at `cap` characters, but a value that is
    /// already longer (the model or a merge wrote it) is not cut off: she can shorten it, not lengthen it.
    public static func typed(_ value: String, over previous: String, cap: Int) -> String {
        String(value.prefix(Swift.max(cap, previous.count)))
    }
}

public enum RejectedKind: String, Sendable, Codable { case alert, update }

/// Where the alert of a refused update stands on this device.
public enum LinkedAlert: String, Sendable, Codable { case listed, queued, rejected, missing }

/// The words for a write the server refused, and what probably caused it.
public enum Rejection {
    static let traceMax = 200

    public static func text(kind: RejectedKind, type: String, number: Int?, written: String, refused: String, code: String) -> String {
        // The type labels read "Stroke alert"; only "Other" lacks the word.
        let name = type.hasSuffix(" alert") ? type : "\(type) alert"
        let what = kind == .update ? "Update \(number ?? 0) to the \(name)" : "The \(name)"
        return "\(what), written \(written), was not accepted by the server at \(refused) (\(code)) and was not sent. Write it again."
    }

    private static let firestoreCodes = [
        1: "cancelled", 2: "unknown", 3: "invalid-argument", 4: "deadline-exceeded", 5: "not-found", 6: "already-exists",
        7: "permission-denied", 8: "resource-exhausted", 9: "failed-precondition", 10: "aborted", 11: "out-of-range",
        12: "unimplemented", 13: "internal", 14: "unavailable", 15: "data-loss", 16: "unauthenticated",
    ]

    /// The error's code by name, as the web SDK names it. Only domain and code: no error text.
    public static func errorName(domain: String, code: Int) -> String {
        guard domain == "FIRFirestoreErrorDomain" else { return "\(domain) \(code)" }
        return firestoreCodes[code] ?? "firestore error \(code)"
    }

    public struct Write: Sendable {
        let code: String
        let fields: AlertFields
        let note: String
        let trace: String?
        let number: Int?
        let etaMinutes: Int?
        let ageSeconds: Double
        let unitMatches: Bool
        let linkedAlert: LinkedAlert?

        /// `number` and `linkedAlert` are for updates. `ageSeconds`: from writing to the server's answer,
        /// both on this device's clock.
        public init(code: String, fields: AlertFields, note: String, trace: String?, number: Int?, etaMinutes: Int?,
                    ageSeconds: Double, unitMatches: Bool, linkedAlert: LinkedAlert?) {
            self.code = code
            self.fields = fields
            self.note = note
            self.trace = trace
            self.number = number
            self.etaMinutes = etaMinutes
            self.ageSeconds = ageSeconds
            self.unitMatches = unitMatches
            self.linkedAlert = linkedAlert
        }
    }

    /// Which conditions of the rules this write probably violated, as far as the device can tell.
    public static func likelyCauses(_ w: Write, format: AlertFormat) -> [String] {
        var causes: [String] = []
        if w.code != "permission-denied" { causes.append("The server answered \(w.code), which is not a refusal by the rules.") }
        let missing = format.fields.map(\.key).filter { w.fields[$0] == nil }.sorted()
        if !missing.isEmpty { causes.append("The alert is missing the fields: \(missing.joined(separator: ", ")).") }
        for v in SendLimits.violations(w.fields, format: format, note: w.note) {
            causes.append("\(v.field) has \(v.length) characters, the limit is \(v.max).")
        }
        if let trace = w.trace, trace.utf16.count > traceMax {
            causes.append("The trace line has \(trace.utf16.count) characters, the limit is \(traceMax).")
        }
        if w.ageSeconds > 24 * 3600 { causes.append("It was written more than 24 hours before the server answered.") }
        if !w.unitMatches { causes.append("It was written for another unit than the one signed in.") }
        if let n = w.number, !(2...50).contains(n) { causes.append("The update number \(n) is outside 2 to 50.") }
        if let eta = w.etaMinutes, !(0...600).contains(eta) { causes.append("The ETA of \(eta) minutes is outside 0 to 600.") }
        switch w.linkedAlert {
        case .rejected: causes.append("The alert this update belongs to was refused too.")
        case .missing: causes.append("The alert this update belongs to is not in this device's list.")
        case .queued: causes.append("The alert this update belongs to is still waiting to be sent.")
        case .listed, nil: break
        }
        return causes.isEmpty
            ? ["None of the conditions this device can check is violated. It cannot check: the alert on the server, its clock against the server's, App Check and the deployed rules."]
            : causes
    }
}

/// What a debug build saves about a refused write. This list is everything that is saved: what the app
/// wrote, without the account's user id, plus the error's code. No error text, no token, no credential.
public struct RejectedWriteRecord: Codable, Sendable, Equatable {
    public let kind: RejectedKind
    public let documentId: String
    public let alertId: String?
    public let number: Int?
    public let alertType: String
    public let fields: AlertFields
    public let sourceText: String
    public let inferenceSource: String
    public let confirmedFlags: [String]
    public let etaMinutes: Int?
    public let unitId: String
    public let trace: String?
    public let writtenAt: Date
    public let refusedAt: Date
    public let errorCode: String
    public let unitMatches: Bool
    public let linkedAlert: LinkedAlert?
    public let likelyCauses: [String]

    public init(kind: RejectedKind, documentId: String, alertId: String?, number: Int?, alertType: String, fields: AlertFields,
                sourceText: String, inferenceSource: String, confirmedFlags: [String], etaMinutes: Int?, unitId: String,
                trace: String?, writtenAt: Date, refusedAt: Date, errorCode: String, unitMatches: Bool,
                linkedAlert: LinkedAlert?, likelyCauses: [String]) {
        self.kind = kind
        self.documentId = documentId
        self.alertId = alertId
        self.number = number
        self.alertType = alertType
        self.fields = fields
        self.sourceText = sourceText
        self.inferenceSource = inferenceSource
        self.confirmedFlags = confirmedFlags
        self.etaMinutes = etaMinutes
        self.unitId = unitId
        self.trace = trace
        self.writtenAt = writtenAt
        self.refusedAt = refusedAt
        self.errorCode = errorCode
        self.unitMatches = unitMatches
        self.linkedAlert = linkedAlert
        self.likelyCauses = likelyCauses
    }
}
