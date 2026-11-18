import FirebaseAILogic
import Foundation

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

    func write(prompt: String, cloudAllowed: Bool) async throws -> Generation {
        let ai = FirebaseAI.firebaseAI(backend: .googleAI())
        // A new session per alert: sessions keep history, and each alert is single-turn.
        let session = cloudAllowed
            ? ai.generativeModelSession(model: .hybridModel(primary: .systemModel(), secondary: .geminiModel(name: cloudModel)))
            : ai.generativeModelSession(model: .systemModel())
        let response = try await session.respond(to: prompt)
        let onDevice = response.rawResponse.modelVersion == Self.onDeviceModelVersion
        return Generation(text: response.content, source: onDevice ? .onDevice : .inCloud)
    }
}
