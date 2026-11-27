import Foundation

/// A value of Vital signs as the board shows it after an update.
public struct ShownItem: Equatable, Sendable {
    public let text: String
    public let changed: Bool
}

/// An update after the first alert: she says only what changed, the model writes it into the same ten
/// lines, and this code merges it into the alert and computes what changed. Pure; mirrors
/// web/src/core/update.ts. Vectors: shared/update-tests.json.
public struct AlertUpdater: Sendable {
    private let checker: Checker
    private let format: AlertFormat

    /// Fields where a new value replaces the old one: the arrival time and the change en route.
    private static let replaced: Set<String> = ["eta", "trend"]

    public init(checker: Checker, format: AlertFormat) {
        self.checker = checker
        self.format = format
    }

    private func split(_ value: String) -> (separator: String, items: [String]) {
        if checker.isNotStated(value) { return ("; ", []) }
        let separator: Character = value.contains(";") || !value.contains(",") ? ";" : ","
        let items = value.split(separator: separator).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ("\(separator) ", items)
    }

    private func key(_ item: String) -> String { checker.canonicalize(item).joined(separator: " ") }

    /// The alert after the update. The alert type stays. ETA and Trend: a stated value replaces the old one.
    /// Vital signs: by label, a new GCS replaces the GCS; a vital sign she did not mention stays; a new one is added.
    /// Every other field: her new items are added after the old ones. A field the update leaves unstated stays.
    public func merge(_ base: AlertFields, _ update: AlertFields) -> AlertFields {
        var merged = base
        for f in format.fields {
            let before = base[f.key] ?? format.notStated
            let after = update[f.key] ?? format.notStated
            if f.key == "alert" || checker.isNotStated(after) { continue }
            if Self.replaced.contains(f.key) || checker.isNotStated(before) {
                merged[f.key] = after
                continue
            }
            let old = split(before)
            var items = old.items
            for item in split(after).items {
                let label = f.key == "vitalSigns" ? checker.vitalLabel(item) : nil
                if let label, let at = items.firstIndex(where: { checker.vitalLabel($0) == label }) {
                    items[at] = item
                } else if !items.contains(where: { key($0) == key(item) }) {
                    items.append(item)
                }
            }
            merged[f.key] = items.isEmpty ? format.notStated : items.joined(separator: f.key == "vitalSigns" ? old.separator : "; ")
        }
        return merged
    }

    private static let wordStartDigit = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])[0-9]"#)

    /// Vital signs as the board shows them after an update: an item whose label had another value before
    /// reads "GCS 14 → 11" (the old item, then the new one from its first number that starts a word).
    /// No arrow without the same label on both sides.
    public func vitalChanges(before: String, after: String) -> [ShownItem] {
        let old = split(before).items
        return split(after).items.map { item in
            guard let label = checker.vitalLabel(item),
                  let previous = old.first(where: { checker.vitalLabel($0) == label }),
                  key(previous) != key(item) else { return ShownItem(text: item, changed: false) }
            let ns = item as NSString
            let at = Self.wordStartDigit.firstMatch(in: item, range: NSRange(location: 0, length: ns.length))?.range.location ?? 0
            return ShownItem(text: "\(previous) → \(at > 0 ? ns.substring(from: at) : item)", changed: true)
        }
    }

    /// A changed ETA as the board and the phone show it, "35 min → 15 min"; nil if it did not change.
    public func etaChange(before: String, after: String) -> String? {
        guard !checker.isNotStated(before), !checker.isNotStated(after), key(before) != key(after) else { return nil }
        return "\(before) → \(after)"
    }

    /// The fields whose value differs between two versions of the alert.
    public func changedFields(_ before: AlertFields, _ after: AlertFields) -> [String] {
        format.fields.map(\.key).filter { key(before[$0] ?? format.notStated) != key(after[$0] ?? format.notStated) }
    }

    /// The check for an update, against both of her notes together: nothing in the merged alert that is
    /// in none of her notes, and nothing from the update note missing from the merged alert.
    public func check(_ merged: AlertFields, alertTypeLabel: String, earlierNotes: [String], updateNote: String) -> [Flag] {
        let all = (earlierNotes + [updateNote]).joined(separator: "\n")
        return checker.check(merged, format: format, source: Checker.sourceText(alertTypeLabel: alertTypeLabel, note: all))
            + checker.checkMissing(merged, format: format, note: updateNote)
    }
}
