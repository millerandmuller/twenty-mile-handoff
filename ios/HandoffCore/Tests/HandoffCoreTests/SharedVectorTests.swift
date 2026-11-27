import Foundation
import XCTest
@testable import HandoffCore

/// Runs the same vectors as web/src/core/*.test.ts, read from ../../shared.
final class SharedVectorTests: XCTestCase {
    private static let shared = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared")

    private func data(_ path: String) throws -> Data {
        try Data(contentsOf: Self.shared.appendingPathComponent(path))
    }

    private func load() throws -> (AlertFormat, Checker) {
        (try AlertFormat(data: data("alert-format.json")), try Checker(rulesData: data("check-rules.json")))
    }

    private struct CheckCases: Decodable {
        struct Case: Decodable { let name: String; let alertType: String; let note: String; let fields: [String: String]; let flags: [String] }
        let cases: [Case]
        let draft: [Case]
    }

    private struct ParseCases: Decodable {
        struct Case: Decodable { let name: String; let output: String; let fields: [String: String] }
        let cases: [Case]
    }

    private struct Scenarios: Decodable {
        struct Scenario: Decodable { let id: String; let alertType: String; let note: String }
        let scenarios: [Scenario]
    }

    func testCheckVectors() throws {
        let (format, checker) = try load()
        let cases = try JSONDecoder().decode(CheckCases.self, from: data("check-tests.json")).cases
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            let source = Checker.sourceText(alertTypeLabel: format.alertTypeLabel(c.alertType), note: c.note)
            let flags = checker.check(c.fields, format: format, source: source).map(\.id)
            XCTAssertEqual(flags, c.flags, c.name)
        }
    }

    func testDraftVectors() throws {
        let (format, checker) = try load()
        let cases = try JSONDecoder().decode(CheckCases.self, from: data("check-tests.json")).draft
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            let flags = checker.checkDraft(c.fields, format: format, alertTypeLabel: format.alertTypeLabel(c.alertType), note: c.note)
            XCTAssertEqual(flags.map(\.id), c.flags, c.name)
        }
        let missing = Flag(field: Flag.noteField, kind: .missing, text: "glucose 112")
        XCTAssertEqual(checker.message(for: missing, fieldLabel: "").title, "“glucose 112” is not in the alert.")
        XCTAssertFalse(checker.message(for: missing, fieldLabel: "").remove)
        let number = Flag(field: "vitalSigns", kind: .number, text: "210")
        XCTAssertEqual(checker.message(for: number, fieldLabel: "Vital signs").title, "“210” in Vital signs.")
    }

    func testParseVectors() throws {
        let (format, checker) = try load()
        let parser = AlertParser(format: format, checker: checker)
        let cases = try JSONDecoder().decode(ParseCases.self, from: data("parse-tests.json")).cases
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            XCTAssertEqual(parser.parse(c.output), c.fields, c.name)
        }
    }

    func testCanonicalize() throws {
        let (_, checker) = try load()
        XCTAssertEqual(checker.canonicalize("12 lead ECG"), ["12", "lead", "ecg"])
        XCTAssertEqual(checker.canonicalize("12-lead"), ["12", "lead", "ecg"])
        XCTAssertEqual(checker.canonicalize("o2 sat 93%"), ["pulse", "oximetry", "93"])
        XCTAssertEqual(checker.canonicalize("facial droop R"), ["facial", "droop", "right"])
        XCTAssertEqual(checker.canonicalize("60s male, 60 mins"), ["60s", "male", "60", "minutes"])
    }

    private struct EditCases: Decodable {
        struct Remove: Decodable { let name: String; let value: String; let flagged: String; let expected: String }
        struct Content: Decodable { let name: String; let fields: [String: String]; let hasContent: Bool }
        let remove: [Remove]
        let content: [Content]
    }

    private struct EtaCases: Decodable {
        struct Case: Decodable { let eta: String; let minutes: Int? }
        let cases: [Case]
    }

    func testEditVectors() throws {
        let (format, checker) = try load()
        let editor = AlertEditor(checker: checker, notStated: format.notStated)
        let cases = try JSONDecoder().decode(EditCases.self, from: data("edit-tests.json"))
        XCTAssertGreaterThan(cases.remove.count, 0)
        for c in cases.remove {
            XCTAssertEqual(editor.removeFlagged(c.value, flaggedText: c.flagged), c.expected, c.name)
        }
        for c in cases.content {
            XCTAssertEqual(format.hasContent(c.fields), c.hasContent, c.name)
        }
    }

    func testEtaVectors() throws {
        let cases = try JSONDecoder().decode(EtaCases.self, from: data("eta-tests.json")).cases
        XCTAssertGreaterThan(cases.count, 0)
        for c in cases {
            XCTAssertEqual(AlertTime.etaMinutes(from: c.eta), c.minutes, c.eta)
        }
    }

    func testMarkUsedWords() throws {
        let (format, checker) = try load()
        let editor = AlertEditor(checker: checker, notStated: format.notStated)
        var fields = format.emptyFields()
        fields["vitalSigns"] = "pulse oximetry 96%; GCS 14"
        let words = editor.markUsedWords("pulse ox 96%, glucose 112", usedTokens: checker.usedSourceTokens(fields))
        XCTAssertEqual(words.filter(\.used).map(\.text), ["pulse", "ox", "96%,"])
        XCTAssertEqual(words.map(\.text).joined(), "pulse ox 96%, glucose 112")
    }

    func testPromptForEveryScenario() throws {
        let (format, _) = try load()
        let template = try String(contentsOf: Self.shared.appendingPathComponent("prompts/alert-prompt.txt"), encoding: .utf8)
        let builder = PromptBuilder(template: template, format: format)
        for s in try JSONDecoder().decode(Scenarios.self, from: data("scenarios/scenarios.json")).scenarios {
            let prompt = builder.build(alertType: s.alertType, note: s.note)
            XCTAssertTrue(prompt.contains(s.note), s.id)
            XCTAssertFalse(prompt.contains("{{"), s.id)
            XCTAssertFalse(PromptBuilder.noteTooLong(s.note), s.id)
            XCTAssertLessThan(Double(prompt.count) / 4, 1500, s.id)
        }
    }

    private struct UpdateCases: Decodable {
        struct Merge: Decodable { let name: String; let base: [String: String]; let update: [String: String]; let expected: [String: String] }
        struct Change: Decodable {
            let name: String; let before: String; let after: String; let expected: [[Shown]]
            /// Each expected item is ["text", changed].
            enum Shown: Decodable {
                case text(String), changed(Bool)
                init(from decoder: Decoder) throws {
                    let c = try decoder.singleValueContainer()
                    if let b = try? c.decode(Bool.self) { self = .changed(b) } else { self = .text(try c.decode(String.self)) }
                }
            }
        }
        struct Check: Decodable { let name: String; let alertType: String; let notes: [String]; let update: String; let fields: [String: String]; let flags: [String] }
        let merge: [Merge]
        let changes: [Change]
        let check: [Check]
    }

    func testUpdateVectors() throws {
        let (format, checker) = try load()
        let updater = AlertUpdater(checker: checker, format: format)
        let cases = try JSONDecoder().decode(UpdateCases.self, from: data("update-tests.json"))
        XCTAssertGreaterThan(cases.merge.count, 0)
        for c in cases.merge {
            XCTAssertEqual(updater.merge(c.base, c.update), c.expected, c.name)
        }
        for c in cases.changes {
            let expected = c.expected.map { pair -> ShownItem in
                guard case let .text(t) = pair[0], case let .changed(b) = pair[1] else { return ShownItem(text: "?", changed: false) }
                return ShownItem(text: t, changed: b)
            }
            XCTAssertEqual(updater.vitalChanges(before: c.before, after: c.after), expected, c.name)
        }
        for c in cases.check {
            let flags = updater.check(c.fields, alertTypeLabel: format.alertTypeLabel(c.alertType), earlierNotes: c.notes, updateNote: c.update)
            XCTAssertEqual(flags.map(\.id), c.flags, c.name)
        }
    }

    private struct TraceCases: Decodable {
        struct Label: Decodable { let source: String; let platform: String; let expected: String }
        struct Trace: Decodable { let name: String; let steps: [ModelTrace.Step]; let expected: String }
        struct CloudError: Decodable { let text: String; let expected: String }
        let labels: [Label]
        let traces: [Trace]
        let errors: [CloudError]
    }

    func testTraceVectors() throws {
        let cases = try JSONDecoder().decode(TraceCases.self, from: data("trace-tests.json"))
        XCTAssertGreaterThan(cases.labels.count, 0)
        for c in cases.labels { XCTAssertEqual(ModelTrace.modelLabel(source: c.source, platform: c.platform), c.expected) }
        for c in cases.traces { XCTAssertEqual(ModelTrace.text(c.steps), c.expected, c.name) }
        XCTAssertGreaterThan(cases.errors.count, 0)
        for c in cases.errors { XCTAssertEqual(ModelTrace.cloudErrorKind(c.text), c.expected, c.text) }
    }

    private struct Step4Edit: Decodable {
        struct Quote: Decodable { let name: String; let value: String; let flag: String; let expected: String }
        struct Marking: Decodable { let name: String; let note: String; let fields: [String: String]; let unmarked: [String] }
        let quote: [Quote]
        let marking: [Marking]
    }

    private struct Step4Eta: Decodable {
        struct Update: Decodable { let writtenAt: String; let eta: Int? }
        struct Window: Decodable { let name: String; let writtenAt: String; let eta: Int?; let updates: [Update]; let now: String; let expected: Bool }
        let window: [Window]
    }

    private struct Step4Update: Decodable {
        struct Eta: Decodable { let name: String; let before: String; let after: String; let expected: String? }
        let eta: [Eta]
    }

    func testQuoteMarkingEtaAndWindowVectors() throws {
        let (format, checker) = try load()
        let editor = AlertEditor(checker: checker, notStated: format.notStated)
        let edit = try JSONDecoder().decode(Step4Edit.self, from: data("edit-tests.json"))
        XCTAssertGreaterThan(edit.quote.count, 0)
        for c in edit.quote { XCTAssertEqual(checker.quote(in: c.value, flagText: c.flag), c.expected, c.name) }
        for c in edit.marking {
            let fields = format.emptyFields().merging(c.fields) { _, new in new }
            let words = editor.markUsedWords(c.note, usedTokens: checker.usedSourceTokens(fields))
            XCTAssertEqual(words.filter { !$0.used && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.map(\.text), c.unmarked, c.name)
        }
        let updater = AlertUpdater(checker: checker, format: format)
        for c in try JSONDecoder().decode(Step4Update.self, from: data("update-tests.json")).eta {
            XCTAssertEqual(updater.etaChange(before: c.before, after: c.after), c.expected, c.name)
        }
        let iso = ISO8601DateFormatter()
        for c in try JSONDecoder().decode(Step4Eta.self, from: data("eta-tests.json")).window {
            let updates = c.updates.map { (writtenAt: iso.date(from: $0.writtenAt)!, etaMinutes: $0.eta) }
            let ok = AlertTime.canUpdate(alertWrittenAt: iso.date(from: c.writtenAt)!, alertEta: c.eta, updates: updates, now: iso.date(from: c.now)!)
            XCTAssertEqual(ok, c.expected, c.name)
        }
    }
}
