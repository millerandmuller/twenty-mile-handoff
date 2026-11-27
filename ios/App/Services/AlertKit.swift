import Foundation
import HandoffCore

/// The shared alert logic, loaded from the `shared` folder bundled into the app
/// (the same files the Chrome app bundles).
struct AlertKit: Sendable {
    let format: AlertFormat
    let checker: Checker
    let parser: AlertParser
    let prompts: PromptBuilder
    let editor: AlertEditor
    let updater: AlertUpdater
    let scenarios: [Scenario]
    let cloudModel: String
    let cloudFallbackKey: String
    let cloudFallbackDefault: Bool
    let collection: String
    let updateCollection: String
    let unitEmailPattern: String
    let texts: Texts

    /// Words shown on both platforms and quoted in the README (shared/ai-config.json).
    struct Texts: Decodable, Sendable {
        let cloudRule: String
        let policyOff: String
        let rewriteButton: String
        let rewriteConsent: String
        let cloudUnavailable: String
        let cloudRefused: String
        let cloudFailed: String
    }

    struct Scenario: Decodable, Identifiable, Sendable {
        let id: String
        let title: String
        let alertType: String
        let note: String
        /// Curated updates after this scenario's first alert (T-01 has one).
        let updates: [ScenarioUpdate]?
    }

    struct ScenarioUpdate: Decodable, Identifiable, Sendable {
        let id: String
        let title: String
        let note: String
        let minutesAfterAlert: Int
    }

    struct ScenarioFile: Decodable { let scenarios: [Scenario] }

    private struct AIConfig: Decodable {
        struct RemoteConfig: Decodable { let cloudFallbackKey: String; let cloudFallbackDefault: Bool }
        let cloudModel: String
        struct Accounts: Decodable { let unitEmailPattern: String }
        let remoteConfig: RemoteConfig
        let collection: String
        let updateCollection: String
        let texts: Texts
        let accounts: Accounts
    }

    enum LoadError: Error { case missing(String) }

    private static func data(_ name: String, _ ext: String, _ subdirectory: String = "shared") throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdirectory) else {
            throw LoadError.missing("\(subdirectory)/\(name).\(ext)")
        }
        return try Data(contentsOf: url)
    }

    static func load() throws -> AlertKit {
        let format = try AlertFormat(data: data("alert-format", "json"))
        let checker = try Checker(rulesData: data("check-rules", "json"))
        let template = String(decoding: try data("alert-prompt", "txt", "shared/prompts"), as: UTF8.self)
        let ai = try JSONDecoder().decode(AIConfig.self, from: data("ai-config", "json"))
        let scenarios = try JSONDecoder().decode(ScenarioFile.self, from: data("scenarios", "json", "shared/scenarios")).scenarios
        return AlertKit(
            format: format,
            checker: checker,
            parser: AlertParser(format: format, checker: checker),
            prompts: PromptBuilder(template: template, format: format),
            editor: AlertEditor(checker: checker, notStated: format.notStated),
            updater: AlertUpdater(checker: checker, format: format),
            scenarios: scenarios,
            cloudModel: ai.cloudModel,
            cloudFallbackKey: ai.remoteConfig.cloudFallbackKey,
            cloudFallbackDefault: ai.remoteConfig.cloudFallbackDefault,
            collection: ai.collection,
            updateCollection: ai.updateCollection,
            unitEmailPattern: ai.accounts.unitEmailPattern,
            texts: ai.texts
        )
    }
}
