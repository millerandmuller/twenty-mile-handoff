import Foundation

/// Fills the shared prompt file (shared/prompts/alert-prompt.txt). Mirrors web/src/core/prompt.ts.
public struct PromptBuilder: Sendable {
    /// Rough limit, well under the 4,096-token on-device ceiling (the brief caps prompt + input at 1,500 tokens).
    public static let maxNoteCharacters = 1500

    private let template: String
    private let format: AlertFormat

    public init(template: String, format: AlertFormat) {
        self.template = template
        self.format = format
    }

    public func build(alertType: String, note: String) -> String {
        template
            .replacingOccurrences(of: "{{ALERT_TYPE}}", with: format.alertTypeLabel(alertType))
            .replacingOccurrences(of: "{{NOTE}}", with: note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func noteTooLong(_ note: String) -> Bool {
        note.trimmingCharacters(in: .whitespacesAndNewlines).count > maxNoteCharacters
    }
}
