import Foundation
import Observation

/// Composition root: builds the services once and hands them to the views.
@MainActor
@Observable
final class AppModel {
    let kit: AlertKit?
    let loadError: String?
    let session: Session
    let store: AlertStore
    let policy: Policy
    let connectivity: Connectivity
    let dictation: Dictation
    let composer: ComposerModel?

    init() {
        let kit: AlertKit?
        let loadError: String?
        do {
            kit = try AlertKit.load()
            loadError = nil
        } catch {
            kit = nil
            loadError = "The alert format could not be loaded: \(error)"
        }
        self.kit = kit
        self.loadError = loadError
        session = Session(unitPattern: kit?.unitEmailPattern ?? "^$")
        store = AlertStore(collection: kit?.collection ?? "alerts", updateCollection: kit?.updateCollection ?? "updates",
                           format: kit?.format)
        policy = Policy(key: kit?.cloudFallbackKey ?? "cloud_fallback_enabled", defaultValue: kit?.cloudFallbackDefault ?? false)
        connectivity = Connectivity()
        dictation = Dictation()
        composer = kit.map { ComposerModel(kit: $0) }
        policy.start()
    }
}
