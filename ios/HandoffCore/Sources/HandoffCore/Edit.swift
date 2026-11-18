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

    /// Removes the list item (split on ";" then ",") that holds the flagged text.
    public func removeFlagged(_ value: String, flaggedText: String) -> String {
        let needle = checker.canonicalize(flaggedText)
        let separator = value.contains(";") ? ";" : ","
        let kept = value.components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !contains(checker.canonicalize($0), needle) }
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
