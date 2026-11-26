import Foundation

/// Parses the model's labelled lines ("VITAL SIGNS: ...") into alert fields.
/// Plan B from the brief: hybrid structured output on iOS is not documented yet,
/// so both clients use the same labelled-line prompt and these rules. Mirrors web/src/core/parse.ts.
public struct AlertParser: Sendable {
    private let format: AlertFormat
    private let checker: Checker
    private let labelToKey: [String: String]

    public init(format: AlertFormat, checker: Checker) {
        self.format = format
        self.checker = checker
        labelToKey = Dictionary(uniqueKeysWithValues: format.fields.map { ($0.label.uppercased(), $0.key) })
    }

    /// Strips list markers and markdown emphasis the model may add around a line.
    private static func clean(_ line: String) -> String {
        var s = Substring(line.replacingOccurrences(of: "\u{FF1A}", with: ":")) // fullwidth colon
        while let c = s.first, c.isWhitespace || ">*-•".contains(c) { s = s.dropFirst() }
        var out = String(s)
        // "1. ETA:" or "2) ALERT:"
        if let r = out.range(of: #"^[0-9]+[.)]\s*"#, options: .regularExpression) { out.removeSubrange(r) }
        return out.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    public func parse(_ output: String) -> AlertFields {
        var raw: [String: String] = [:]
        for line in output.components(separatedBy: .newlines) {
            let cleaned = AlertParser.clean(line)
            guard let colon = cleaned.firstIndex(of: ":"), colon != cleaned.startIndex else { continue }
            let label = cleaned[..<colon].split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
            let value = cleaned[cleaned.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let key = labelToKey[label], raw[key] == nil else { continue } // first value wins
            raw[key] = value
        }
        return tidy(raw)
    }

    private struct FieldItems {
        let separator: String
        var items: [String]
    }

    /// A list item that says nothing: "not stated", or a label followed by it ("last known well not stated").
    private func saysNothing(_ item: String) -> Bool {
        if checker.isNotStated(item) { return true }
        let tokens = checker.canonicalize(item)
        return tokens.count >= 2 && tokens[tokens.count - 2] == "not" && tokens[tokens.count - 1] == "stated"
    }

    private func splitItems(_ value: String) -> FieldItems {
        let separator = value.contains(";") ? ";" : ","
        let items = value.components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return FieldItems(separator: separator, items: items)
    }

    private func itemKey(_ item: String) -> String {
        checker.canonicalize(item).joined(separator: " ")
    }

    /// Mirrors tidy() in web/src/core/parse.ts: drops items that say nothing, and keeps a fact
    /// repeated in two fields only in the later one (the chief complaint keeps its items instead).
    /// Only removes; never adds or rewords.
    private func tidy(_ raw: [String: String]) -> AlertFields {
        var fields = format.emptyFields()
        var split: [String: FieldItems] = [:]
        for f in format.fields {
            guard let value = raw[f.key] else { continue }
            var parts = splitItems(value)
            parts.items = parts.items.filter { !saysNothing($0) }
            split[f.key] = parts
        }
        for (index, f) in format.fields.enumerated() {
            guard let own = split[f.key] else { continue }
            // The ETA, the alert type and the chief complaint are never removed as repeats: they anchor the card.
            if f.key == "eta" || f.key == "alert" || f.key == "chiefComplaint" {
                fields[f.key] = own.items.isEmpty ? format.notStated : own.items.joined(separator: own.separator == ";" ? "; " : ", ")
                continue
            }
            var later = Set<String>()
            // Present condition also drops what only repeats the chief complaint.
            var others = Array(format.fields.dropFirst(index + 1))
            if f.key == "presentCondition" { others += format.fields.filter { $0.key == "chiefComplaint" } }
            for g in others {
                for item in split[g.key]?.items ?? [] {
                    later.insert(itemKey(item))
                    for sub in item.components(separatedBy: ",") { later.insert(itemKey(sub)) }
                }
            }
            let repeated: (String) -> Bool = { item in
                later.contains(self.itemKey(item)) || item.components(separatedBy: ",").allSatisfy {
                    $0.trimmingCharacters(in: .whitespaces).isEmpty || later.contains(self.itemKey($0))
                }
            }
            let kept = own.items.filter { !repeated($0) }
            fields[f.key] = kept.isEmpty ? format.notStated : kept.joined(separator: own.separator == ";" ? "; " : ", ")
        }
        return fields
    }
}
