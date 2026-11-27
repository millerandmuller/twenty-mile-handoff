import Foundation

/// One thing the medic must see before sending: a value in the alert that is not in her input,
/// a part with the wrong shape, or (field "note") a value she said that is in no field.
public struct Flag: Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable { case number, term, label, place, unlabelled, missing }
    public static let noteField = "note"
    public let field: String
    public let kind: Kind
    public let text: String
    public var id: String { "\(field):\(kind.rawValue):\(text)" }
}

/// The words shown for a flag; the same on both clients (shared/check-rules.json).
public struct FlagMessage: Decodable, Equatable, Sendable {
    public var title: String
    public let detail: String
    public let confirm: String
    public let remove: Bool
}

/// A run of original characters (UTF-16 offsets) and the canonical tokens it became.
public struct CanonicalGroup: Equatable, Sendable {
    public let start: Int
    public let end: Int
    public let canonical: [String]
}

/// The check in two directions, implemented from shared/check-rules.json.
/// "Only what she said": numbers, listed terms and negations in the alert must be in her input; no field
/// holds a label alone; vital signs sit in Vital signs with their label. "Everything she said": numbers
/// and listed terms of her note must be in the alert. Mirrors web/src/core/check.ts; both pass shared/check-tests.json.
public struct Checker: Sendable {
    private struct Rules: Decodable {
        let synonyms: [String: [String]]
        let terms: [String]
        let notStatedValues: [String]
        let negations: [String]
        let vitals: [String]
        let labelWords: [String]
        let missingGap: Int
        let labelGap: Int
        let messages: [String: FlagMessage]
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
    private let negations: Set<String>
    private let vitals: [[String]]
    private let labelTokens: Set<String>
    private let missingGap: Int
    private let labelGap: Int
    private let messages: [String: FlagMessage]
    // "70s" is one number token, so an age band never matches the bare number "70".
    private static let tokenPattern = try! NSRegularExpression(pattern: #"[0-9]+(?:[.:][0-9]+)*s(?![a-z0-9])|[0-9]+(?:[.:][0-9]+)*|[a-z0-9]+"#)
    private static let numberPattern = try! NSRegularExpression(pattern: #"^[0-9]+(?:[.:][0-9]+)*s?$"#)
    private static let sentenceEnd = try! NSRegularExpression(pattern: #"[.;]\s|\n"#)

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
        negations = Set(rules.negations)
        vitals = rules.vitals.map(Checker.tokenize)
        labelTokens = Set((rules.labelWords + rules.vitals).flatMap(Checker.tokenize))
        missingGap = rules.missingGap
        labelGap = rules.labelGap
        messages = rules.messages
    }

    /// The words shown for a flag. With the field's value, a flagged term is quoted as it stands in the alert
    /// ("12-lead", not the normalized "ecg"), so she sees which word is meant.
    public func message(for flag: Flag, fieldLabel: String, fieldValue: String? = nil) -> FlagMessage {
        var m = messages[flag.kind.rawValue] ?? FlagMessage(title: "“{text}”", detail: "", confirm: "Keep it", remove: false)
        let text = fieldValue.map { quote(in: $0, flagText: flag.text) } ?? flag.text
        m.title = m.title.replacingOccurrences(of: "{field}", with: fieldLabel).replacingOccurrences(of: "{text}", with: text)
        return m
    }

    /// The words of a field value that a flag's normalized text came from: "ecg" in "12-lead done" is "12-lead",
    /// "systolic blood pressure" in "SBP 178" is "SBP". Falls back to the flag's text. Vectors: shared/edit-tests.json.
    public func quote(in value: String, flagText: String) -> String {
        let needle = Checker.tokenize(flagText)
        let folded = value.precomposedStringWithCompatibilityMapping.lowercased()
        guard !needle.isEmpty, (folded as NSString).length == (value as NSString).length else { return flagText }
        let groups = canonicalGroups(value)
        var tokens: [String] = []
        var groupOf: [Int] = []
        for (i, g) in groups.enumerated() {
            for t in g.canonical {
                tokens.append(t)
                groupOf.append(i)
            }
        }
        guard needle.count <= tokens.count else { return flagText }
        for i in 0...(tokens.count - needle.count) where Checker.matches(tokens, at: i, needle) {
            let start = groups[groupOf[i]].start
            let end = groups[groupOf[i + needle.count - 1]].end
            return (value as NSString).substring(with: NSRange(location: start, length: end - start))
        }
        return flagText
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

    /// The parts of a field value, split on ";" and ",".
    private static func subItems(_ value: String) -> [String] {
        value.components(separatedBy: CharacterSet(charactersIn: ";,"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private func hasVital(_ tokens: [String]) -> Bool {
        vitals.contains { Checker.contains(tokens, $0) }
    }

    private static func count(_ haystack: [String], _ needle: [String]) -> Int {
        var count = 0
        var i = 0
        while i + needle.count <= haystack.count {
            if matches(haystack, at: i, needle) {
                count += 1
                i += needle.count
            } else {
                i += 1
            }
        }
        return count
    }

    /// True when her input gives this number to this vital sign ("SBP 178", "GCS is 14").
    private func labelled(in source: [String], _ vital: [String], _ number: String) -> Bool {
        guard vital.count <= source.count else { return false }
        for i in 0...(source.count - vital.count) where Checker.matches(source, at: i, vital) {
            for k in 0...labelGap {
                let at = i + vital.count + k
                guard at < source.count else { break }
                if source[at] == number { return true }
                if Checker.isNumber(source[at]) { break }
            }
        }
        return false
    }

    /// Numbers that follow a vital-sign label which her input gives a different number.
    private func swappedNumbers(_ itemTokens: [String], source: [String]) -> [String] {
        var swapped: [String] = []
        for (j, t) in itemTokens.enumerated() where Checker.isNumber(t) {
            let labels = vitals.filter { j >= $0.count && Checker.matches(itemTokens, at: j - $0.count, $0) }
            if !labels.isEmpty, !labels.contains(where: { labelled(in: source, $0, t) }) { swapped.append(t) }
        }
        return swapped
    }

    private func checkField(_ key: String, _ value: String, source: [String], sourceNumbers: Set<String>) -> [Flag] {
        if isNotStated(value) { return [] }
        var flags: [Flag] = []
        var seen = Set<String>()
        func add(_ kind: Flag.Kind, _ text: String) {
            let flag = Flag(field: key, kind: kind, text: text)
            if seen.insert(flag.id).inserted { flags.append(flag) }
        }
        // Shape of each part: a label with no value, a vital sign outside Vital signs, or a part of
        // Vital signs with no vital-sign label. A label-only part gets that one flag; its words are
        // not checked again as terms.
        var toks: [String] = []
        for item in Checker.subItems(value) {
            let itemTokens = canonicalize(item)
            if itemTokens.isEmpty || isNotStated(item) { continue }
            if itemTokens.allSatisfy(labelTokens.contains) {
                add(.label, item)
                continue
            }
            if key == "vitalSigns", !hasVital(itemTokens) {
                add(.unlabelled, item)
            } else if key != "vitalSigns", hasVital(itemTokens), itemTokens.contains(where: Checker.isNumber) {
                add(.place, item)
            }
            for n in swappedNumbers(itemTokens, source: source) { add(.number, n) }
            toks.append(contentsOf: itemTokens)
            toks.append("|")
        }
        var i = 0
        while i < toks.count {
            if Checker.isNumber(toks[i]) {
                if !sourceNumbers.contains(toks[i]) { add(.number, toks[i]) }
                i += 1
                continue
            }
            if negations.contains(toks[i]) {
                // "no injuries" is hers only if she said "no" next to the same word.
                let before = i > 0 && Checker.contains(source, [toks[i - 1], toks[i]])
                let after = i + 1 < toks.count && Checker.contains(source, [toks[i], toks[i + 1]])
                if !before, !after { add(.term, toks[i]) }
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

    /// Only what she said: values and shapes in the alert that her input does not support.
    public func check(_ fields: AlertFields, format: AlertFormat, source: String) -> [Flag] {
        let sourceTokens = canonicalize(source)
        let sourceNumbers = Set(sourceTokens.filter(Checker.isNumber))
        return format.fields.flatMap { f in
            checkField(f.key, fields[f.key] ?? format.notStated, source: sourceTokens, sourceNumbers: sourceNumbers)
        }
    }

    /// Everything she said: numbers and listed terms of the note must be in the alert at least as often
    /// as she said them, and a negation of hers must still stand next to the same word.
    /// Neighbouring missing values become one flag, in her own words ("glucose 112").
    public func checkMissing(_ fields: AlertFields, format: AlertFormat, note: String) -> [Flag] {
        var alert: [String] = []
        for f in format.fields {
            let value = fields[f.key] ?? format.notStated
            if !isNotStated(value) { alert.append(contentsOf: canonicalize(value) + ["|"]) }
        }
        let groups = canonicalGroups(note)
        var tokens: [String] = []
        var groupOf: [Int] = []
        for (index, g) in groups.enumerated() {
            for t in g.canonical {
                tokens.append(t)
                groupOf.append(index)
            }
        }
        // Per group: nil = not a checked value, true = missing, false = present.
        var missing = [Bool?](repeating: nil, count: groups.count)
        func mark(_ from: Int, _ to: Int, _ isMissing: Bool) {
            for g in groupOf[from]...groupOf[to] { missing[g] = missing[g] == true || isMissing }
        }
        var said: [String: Int] = [:]
        // True when the alert holds this value fewer times than she has said it so far.
        func short(_ value: [String]) -> Bool {
            let key = value.joined(separator: " ")
            said[key, default: 0] += 1
            return Checker.count(alert, value) < said[key]!
        }
        var i = 0
        while i < tokens.count {
            if negations.contains(tokens[i]) {
                let before = i > 0 && Checker.contains(alert, [tokens[i - 1], tokens[i]])
                let after = i + 1 < tokens.count && Checker.contains(alert, [tokens[i], tokens[i + 1]])
                if !before, !after { mark(i, min(i + 1, tokens.count - 1), true) }
                i += 1
                continue
            }
            if let term = terms.first(where: { Checker.matches(tokens, at: i, $0) }) {
                mark(i, i + term.count - 1, short(term))
                i += term.count
            } else {
                if Checker.isNumber(tokens[i]) { mark(i, i, short([tokens[i]])) }
                i += 1
            }
        }
        // Offsets belong to the normalized text; if normalizing changed the length, quote the normalized words.
        let folded = note.precomposedStringWithCompatibilityMapping.lowercased()
        let ns = folded as NSString
        let original = note as NSString
        let sameLength = ns.length == original.length
        var flags: [Flag] = []
        var seen = Set<String>()
        var g = 0
        while g < groups.count {
            guard missing[g] == true else { g += 1; continue }
            var end = g
            var next = g + 1
            while next < groups.count, next - end <= missingGap + 1 {
                // One flag per statement: never join across a sentence end or a semicolon.
                let between = NSRange(location: groups[next - 1].end, length: max(0, groups[next].start - groups[next - 1].end))
                if between.location + between.length <= ns.length, Checker.sentenceEnd.firstMatch(in: folded, range: between) != nil { break }
                if missing[next] == true { end = next } else if missing[next] == false { break }
                next += 1
            }
            let range = NSRange(location: groups[g].start, length: groups[end].end - groups[g].start)
            let text = sameLength ? original.substring(with: range) : groups[g...end].flatMap(\.canonical).joined(separator: " ")
            if seen.insert(text).inserted { flags.append(Flag(field: Flag.noteField, kind: .missing, text: text)) }
            g = end + 1
        }
        return flags
    }

    /// Both directions: what the review screen shows and what blocks sending.
    public func checkDraft(_ fields: AlertFields, format: AlertFormat, alertTypeLabel: String, note: String) -> [Flag] {
        check(fields, format: format, source: Checker.sourceText(alertTypeLabel: alertTypeLabel, note: note))
            + checkMissing(fields, format: format, note: note)
    }

    /// The vital-sign label of a list item, canonical ("SBP 178" "systolic blood pressure"); nil if it has none.
    public func vitalLabel(_ item: String) -> String? {
        let tokens = canonicalize(item)
        let longestFirst = vitals.sorted { $0.count > $1.count }
        for i in tokens.indices {
            if let hit = longestFirst.first(where: { Checker.matches(tokens, at: i, $0) }) { return hit.joined(separator: " ") }
        }
        return nil
    }

    /// Canonical tokens of the alert, used to highlight which of her words made it in.
    public func usedSourceTokens(_ fields: AlertFields) -> Set<String> {
        var used = Set<String>()
        for (key, value) in fields where !isNotStated(value) {
            used.formUnion(canonicalize(value))
            // "ETA 35 min": the label word she said reached the alert as the ETA line.
            if key == "eta" { used.insert("eta") }
        }
        return used
    }
}
