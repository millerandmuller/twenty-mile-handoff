import FirebaseAILogic
import Foundation
import HandoffCore

/// Firebase AI Logic hybrid inference on the iPhone.
/// Before consent: Apple's on-device model only. After the medic agrees to the cloud for this alert:
/// HybridModel with the on-device model as primary and Gemini in the cloud as fallback.
/// The source shown on the badge comes from the response's model version.
struct AlertWriter: Sendable {
    enum Source: String, Sendable { case onDevice = "on_device", inCloud = "in_cloud", manual }

    enum DeviceState: Equatable, Sendable {
        case available, appleIntelligenceOff, downloading, notEligible, unknown

        var text: String {
            switch self {
            case .available: "On-device model ready"
            case .appleIntelligenceOff: "Apple Intelligence is off"
            case .downloading: "On-device model downloading"
            case .notEligible: "This iPhone has no on-device model"
            case .unknown: "On-device model unavailable"
            }
        }
    }

    struct Generation: Sendable {
        let text: String
        let source: Source
    }

    /// The model version Firebase AI Logic reports for Apple's on-device model.
    static let onDeviceModelVersion = "apple-foundation-models-system-language-model"

    private let cloudModel: String

    init(cloudModel: String) {
        self.cloudModel = cloudModel
    }

    static func deviceState() -> DeviceState {
        switch FirebaseAI.SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.appleIntelligenceNotEnabled): .appleIntelligenceOff
        case .unavailable(.modelNotReady): .downloading
        case .unavailable(.deviceNotEligible): .notEligible
        case .unavailable: .unknown
        }
    }

    /// Greedy sampling on the device and temperature 0 in the cloud: the same note gives the same alert.
    /// Measured on the iPhone 16: with the default random sampling the Apple model invented values
    /// in some runs ("glucose 88", "allergy: aspirin"); with greedy sampling it did not.
    private static let options: ResponseGenerationOptions = .hybrid(
        gemini: GenerationConfig(temperature: 0),
        foundationModels: FirebaseAI.GenerationOptions(sampling: .greedy)
    )

    func write(prompt: String, cloudAllowed: Bool) async throws -> Generation {
        let ai = FirebaseAI.firebaseAI(backend: .googleAI())
        // A new session per alert: sessions keep history, and each alert is single-turn.
        let session = cloudAllowed
            ? ai.generativeModelSession(model: .hybridModel(primary: .systemModel(), secondary: .geminiModel(name: cloudModel)))
            : ai.generativeModelSession(model: .systemModel())
        let response = try await session.respond(to: prompt, options: Self.options)
        let onDevice = response.rawResponse.modelVersion == Self.onDeviceModelVersion
        return Generation(text: response.content, source: onDevice ? .onDevice : .inCloud)
    }
}

#if DEBUG
    import UIKit

    /// Debug-only measurement: runs every curated scenario N times through the on-device model and
    /// prints one JSON line per run, then exits. Never part of a release build. Start it with
    /// `ios/scripts/measure-ios.sh`.
    enum MeasureRun {
        static var requestedRuns: Int { UserDefaults.standard.integer(forKey: "measure") }

        static func run() async {
            setvbuf(stdout, nil, _IONBF, 0)
            // On-device inference only runs in the foreground: keep the screen awake for the whole run.
            await MainActor.run { UIApplication.shared.isIdleTimerDisabled = true }
            let env = ProcessInfo.processInfo.environment
            func override(_ key: String) -> Data? { env[key].flatMap { Data(base64Encoded: $0) } }
            guard let kit = try? AlertKit.load() else { print("MEASURE ERROR shared files missing"); exit(1) }
            var prompts = kit.prompts
            if let data = override("MEASURE_TEMPLATE_B64") {
                prompts = PromptBuilder(template: String(decoding: data, as: UTF8.self), format: kit.format)
            }
            var scenarios = kit.scenarios
            if let data = override("MEASURE_SCENARIOS_B64"), let file = try? JSONDecoder().decode(AlertKit.ScenarioFile.self, from: data) {
                scenarios = file.scenarios
            }
            let label = env["MEASURE_LABEL"] ?? "ios"
            let writer = AlertWriter(cloudModel: kit.cloudModel)
            print("MEASURE START \(AlertWriter.deviceState()) runs=\(requestedRuns) scenarios=\(scenarios.count)")
            for s in scenarios {
                for _ in 0..<requestedRuns {
                    let started = Date()
                    var row: [String: Any] = ["key": "\(label):\(s.id)"]
                    do {
                        let g = try await writer.write(prompt: prompts.build(alertType: s.alertType, note: s.note), cloudAllowed: false)
                        row["out"] = g.text
                        row["source"] = g.source.rawValue
                    } catch {
                        row["out"] = ""
                        row["error"] = "\(error)"
                    }
                    row["ms"] = Int(Date().timeIntervalSince(started) * 1000)
                    let json = (try? JSONSerialization.data(withJSONObject: row)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                    print("MEASURE ROW \(json)")
                }
            }
            print("MEASURE DONE")
            exit(0)
        }
    }
#endif
