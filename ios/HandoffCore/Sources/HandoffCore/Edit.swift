import Foundation

/// A word (or run of spaces) of the note, marked when it made it into the alert.
public struct NoteWord: Equatable, Sendable {
    public let text: String
    public let used: Bool
}

/// Pure editing helpers for the composer. Mirrors web/src/core/edit.ts.
public struct AlertEditor: Sendable {
    private let checker: Checker
    private let notStated: String

    public init(checker: Checker, notStated: String) {
        self.checker = checker
        self.notStated = notStated
    }

    private func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        for i in 0...(haystack.count - needle.count) where Array(haystack[i..<(i + needle.count)]) == needle { return true }
        return false
    }

    private static let unitWords: Set<String> = ["mmhg", "mg/dl", "mg", "%", "bpm", "min", "mins", "minutes", "kg", "mmol/l"]

    private func wordHasNumber(_ word: String) -> Bool {
        checker.canonicalize(word).contains(where: Checker.isNumber)
    }

    /// Inside an item that holds other numbers ("GCS 14 temp 101"), removes only the flagged
    /// number with its label words before it and a unit after it. Nil if not applicable.
    private func removeNumberPair(_ item: String, _ flagged: [String]) -> String? {
        let words = item.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let at = words.firstIndex(where: { contains(checker.canonicalize($0), flagged) }) else { return nil }
        let others = words.enumerated().filter { $0.offset != at && wordHasNumber($0.element) }.count
        guard others > 0 else { return nil }
        var start = at
        while start > 0, !wordHasNumber(words[start - 1]), !(words[start - 1].hasSuffix(",") || words[start - 1].hasSuffix(";")) {
            start -= 1
        }
        var end = at + 1
        if end < words.count {
            var unit = words[end].lowercased()
            if let last = unit.last, ",;.".contains(last) { unit.removeLast() }
            if Self.unitWords.contains(unit) { end += 1 }
        }
        var joined = (Array(words[..<start]) + Array(words[end...])).joined(separator: " ")
        while let last = joined.last, last == "," || last == ";" || last.isWhitespace { joined.removeLast() }
        return joined.trimmingCharacters(in: .whitespaces)
    }

    /// Removes the flagged text from a field. If its list item (split on ";" then ",") holds other
    /// numbers, only the flagged number and its label go; otherwise the whole item goes.
    public func removeFlagged(_ value: String, flaggedText: String) -> String {
        let needle = checker.canonicalize(flaggedText)
        let isNumber = needle.count == 1 && Checker.isNumber(needle[0])
        let separator = value.contains(";") ? ";" : ","
        var kept: [String] = []
        for raw in value.components(separatedBy: separator) {
            let item = raw.trimmingCharacters(in: .whitespaces)
            if item.isEmpty { continue }
            if !contains(checker.canonicalize(item), needle) {
                kept.append(item)
                continue
            }
            if isNumber, let narrowed = removeNumberPair(item, needle), !narrowed.isEmpty { kept.append(narrowed) }
        }
        let joined = kept.joined(separator: separator == ";" ? "; " : ", ").trimmingCharacters(in: .whitespaces)
        return joined.isEmpty || checker.isNotStated(joined) ? notStated : joined
    }

    /// Splits the note into words and spaces; words in a canonical group used by the alert are marked.
    public func markUsedWords(_ note: String, usedTokens: Set<String>) -> [NoteWord] {
        let used = checker.canonicalGroups(note)
            .filter { $0.canonical.contains(where: usedTokens.contains) }
            .map { ($0.start, $0.end) }
        var words: [NoteWord] = []
        var offset = 0
        var current = ""
        var currentIsSpace: Bool?
        func flush() {
            guard !current.isEmpty else { return }
            let length = (current as NSString).length
            let start = offset
            let end = offset + length
            let isSpace = currentIsSpace ?? false
            words.append(NoteWord(text: current, used: !isSpace && used.contains { start < $0.1 && end > $0.0 }))
            offset = end
            current = ""
        }
        for ch in note {
            let isSpace = ch.isWhitespace
            if let c = currentIsSpace, c != isSpace { flush() }
            currentIsSpace = isSpace
            current.append(ch)
        }
        flush()
        return words
    }
}
