import Foundation

/// One value in the alert that is not in the medic's input.
public struct Flag: Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable { case number, term }
    public let field: String
    public let kind: Kind
    public let text: String
    public var id: String { "\(field):\(kind.rawValue):\(text)" }
}

/// A run of original characters (UTF-16 offsets) and the canonical tokens it became.
public struct CanonicalGroup: Equatable, Sendable {
    public let start: Int
    public let end: Int
    public let canonical: [String]
}

/// The check "only what she said", implemented from shared/check-rules.json.
/// Mirrors web/src/core/check.ts; both pass shared/check-tests.json.
public struct Checker: Sendable {
    private struct Rules: Decodable {
        let synonyms: [String: [String]]
        let terms: [String]
        let notStatedValues: [String]
    }

    private struct Phrase: Sendable {
        let tokens: [String]
        let canonical: [String]
    }

    private struct Token {
        let text: String
        let start: Int
        let end: Int
    }

    private let phrases: [Phrase]
    private let terms: [[String]]
    private let notStatedValues: Set<String>
    private static let tokenPattern = try! NSRegularExpression(pattern: #"[0-9]+(?:[.:][0-9]+)*|[a-z0-9]+"#)
    private static let numberPattern = try! NSRegularExpression(pattern: #"^[0-9]+(?:[.:][0-9]+)*$"#)

    public init(rulesData: Data) throws {
        let rules = try JSONDecoder().decode(Rules.self, from: rulesData)
        var built: [Phrase] = []
        for (canonical, variants) in rules.synonyms {
            let canon = Checker.tokenize(canonical)
            for v in [canonical] + variants {
                let t = Checker.tokenize(v)
                if !t.isEmpty { built.append(Phrase(tokens: t, canonical: canon)) }
            }
        }
        phrases = built.sorted { $0.tokens.count > $1.tokens.count }
        terms = rules.terms.map(Checker.tokenize).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        notStatedValues = Set(rules.notStatedValues.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
    }

    // MARK: tokens

    private static func tokens(_ text: String) -> [Token] {
        // NFKC folds fullwidth digits and letters to ASCII, as on the web.
        let lower = text.precomposedStringWithCompatibilityMapping.lowercased()
        let ns = lower as NSString
        return tokenPattern.matches(in: lower, range: NSRange(location: 0, length: ns.length)).map {
            Token(text: ns.substring(with: $0.range), start: $0.range.location, end: $0.range.location + $0.range.length)
        }
    }

    public static func tokenize(_ text: String) -> [String] {
        tokens(text).map(\.text)
    }

    static func isNumber(_ token: String) -> Bool {
        numberPattern.firstMatch(in: token, range: NSRange(location: 0, length: (token as NSString).length)) != nil
    }

    private static func matches(_ tokens: [String], at index: Int, _ phrase: [String]) -> Bool {
        guard index + phrase.count <= tokens.count else { return false }
        for (offset, t) in phrase.enumerated() where tokens[index + offset] != t { return false }
        return true
    }

    private static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard needle.count <= haystack.count else { return false }
        for i in 0...(haystack.count - needle.count) where matches(haystack, at: i, needle) { return true }
        return false
    }

    public func isNotStated(_ value: String) -> Bool {
        notStatedValues.contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// One left-to-right pass; the longest synonym wins, consumed tokens are not re-matched.
    public func canonicalGroups(_ text: String) -> [CanonicalGroup] {
        let toks = Checker.tokens(text)
        let words = toks.map(\.text)
        var groups: [CanonicalGroup] = []
        var i = 0
        while i < toks.count {
            let hit = phrases.first { Checker.matches(words, at: i, $0.tokens) }
            let length = hit?.tokens.count ?? 1
            groups.append(CanonicalGroup(start: toks[i].start, end: toks[i + length - 1].end, canonical: hit?.canonical ?? [words[i]]))
            i += length
        }
        return groups
    }

    public func canonicalize(_ text: String) -> [String] {
        canonicalGroups(text).flatMap(\.canonical)
    }

    // MARK: check

    /// The medic's own input: the alert type she picked plus what she said or typed.
    public static func sourceText(alertTypeLabel: String, note: String) -> String {
        "\(alertTypeLabel). \(note)"
    }

    private func checkField(_ key: String, _ value: String, source: [String], sourceNumbers: Set<String>) -> [Flag] {
        if isNotStated(value) { return [] }
        let toks = canonicalize(value)
        var flags: [Flag] = []
        var seen = Set<String>()
        func add(_ kind: Flag.Kind, _ text: String) {
            let flag = Flag(field: key, kind: kind, text: text)
            if seen.insert(flag.id).inserted { flags.append(flag) }
        }
        var i = 0
        while i < toks.count {
            if Checker.isNumber(toks[i]) {
                if !sourceNumbers.contains(toks[i]) { add(.number, toks[i]) }
                i += 1
                continue
            }
            if let term = terms.first(where: { Checker.matches(toks, at: i, $0) }) {
                if !Checker.contains(source, term) { add(.term, term.joined(separator: " ")) }
                i += term.count
                continue
            }
            i += 1
        }
        return flags
    }

    public func check(_ fields: AlertFields, format: AlertFormat, source: String) -> [Flag] {
        let sourceTokens = canonicalize(source)
        let sourceNumbers = Set(sourceTokens.filter(Checker.isNumber))
        return format.fields.flatMap { f in
            checkField(f.key, fields[f.key] ?? format.notStated, source: sourceTokens, sourceNumbers: sourceNumbers)
        }
    }

    /// Canonical tokens of the alert, used to highlight which of her words made it in.
    public func usedSourceTokens(_ fields: AlertFields) -> Set<String> {
        var used = Set<String>()
        for value in fields.values where !isNotStated(value) {
            used.formUnion(canonicalize(value))
        }
        return used
    }
}
