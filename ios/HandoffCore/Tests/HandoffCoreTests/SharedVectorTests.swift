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
    }

    func testEditHelpers() throws {
        let (format, checker) = try load()
        let editor = AlertEditor(checker: checker, notStated: format.notStated)
        XCTAssertEqual(editor.removeFlagged("SBP 210; pulse oximetry 96%; GCS 14", flaggedText: "210"), "pulse oximetry 96%; GCS 14")
        XCTAssertEqual(editor.removeFlagged("SBP falling since scene, possible shock", flaggedText: "shock"), "SBP falling since scene")
        XCTAssertEqual(editor.removeFlagged("aspirin given; IV in", flaggedText: "intravenous"), "aspirin given")
        XCTAssertEqual(editor.removeFlagged("anterior STEMI", flaggedText: "anterior"), "not stated")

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

    func testEta() {
        XCTAssertEqual(AlertTime.etaMinutes(from: "35 min"), 35)
        XCTAssertNil(AlertTime.etaMinutes(from: "not stated"))
    }
}
