import Foundation

/// The alert format from shared/alert-format.json (field order from the protocol reference).
public struct AlertFormat: Decodable, Sendable {
    public struct Field: Decodable, Sendable, Identifiable {
        public let key: String
        public let label: String
        public let hint: String
        public var id: String { key }
    }

    public struct AlertType: Decodable, Sendable, Identifiable, Hashable {
        public let key: String
        public let label: String
        public var id: String { key }
    }

    public let reference: String
    public let alertTypes: [AlertType]
    public let fields: [Field]
    public let notStated: String

    public init(data: Data) throws {
        self = try JSONDecoder().decode(AlertFormat.self, from: data)
    }

    public func alertTypeLabel(_ key: String) -> String {
        alertTypes.first { $0.key == key }?.label ?? "Other"
    }

    /// True when the alert says anything beyond its type: a draft with only "not stated" cannot be sent.
    public func hasContent(_ fields: AlertFields) -> Bool {
        self.fields.contains { f in
            guard f.key != "alert" else { return false }
            let v = (fields[f.key] ?? notStated).trimmingCharacters(in: .whitespaces).lowercased()
            return v != notStated && v.contains { $0.isLetter || $0.isNumber }
        }
    }

    public func emptyFields() -> AlertFields {
        Dictionary(uniqueKeysWithValues: fields.map { ($0.key, notStated) })
    }
}

/// Field key to value, e.g. "vitalSigns" to "SBP 178; GCS 14".
public typealias AlertFields = [String: String]
