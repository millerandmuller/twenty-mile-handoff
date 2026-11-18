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
        var s = Substring(line)
        while let c = s.first, c.isWhitespace || ">*-•".contains(c) { s = s.dropFirst() }
        return String(s).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    public func parse(_ output: String) -> AlertFields {
        var fields = format.emptyFields()
        var seen = Set<String>()
        for raw in output.components(separatedBy: .newlines) {
            let line = AlertParser.clean(raw)
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { continue }
            let label = line[..<colon].split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let key = labelToKey[label], !seen.contains(key) else { continue }
            seen.insert(key)
            fields[key] = checker.isNotStated(value) ? format.notStated : value
        }
        return fields
    }
}
