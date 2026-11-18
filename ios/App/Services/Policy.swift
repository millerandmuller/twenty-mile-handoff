import FirebaseRemoteConfig
import Foundation
import Observation

/// Remote Config policy: the service can switch the cloud fallback off for all devices.
/// Offline, the last fetched value (or the default) stays in force.
@MainActor
@Observable
final class Policy {
    private(set) var cloudFallbackEnabled: Bool

    private let key: String
    private var updates: ConfigUpdateListenerRegistration?

    init(key: String, defaultValue: Bool) {
        self.key = key
        cloudFallbackEnabled = defaultValue
        let rc = RemoteConfig.remoteConfig()
        let settings = RemoteConfigSettings()
        settings.minimumFetchInterval = 60
        rc.configSettings = settings
        rc.setDefaults([key: NSNumber(value: defaultValue)])
        cloudFallbackEnabled = rc[key].boolValue
    }

    func start() {
        let rc = RemoteConfig.remoteConfig()
        rc.fetchAndActivate { [weak self] _, error in
            if let error { print("Remote Config fetch failed; keeping the last value: \(error)") }
            Task { @MainActor in self?.refresh() }
        }
        updates = rc.addOnConfigUpdateListener { [weak self] _, error in
            if let error {
                print("Remote Config real-time updates unavailable: \(error)")
                return
            }
            rc.activate { _, _ in Task { @MainActor in self?.refresh() } }
        }
    }

    private func refresh() {
        cloudFallbackEnabled = RemoteConfig.remoteConfig()[key].boolValue
    }
}
