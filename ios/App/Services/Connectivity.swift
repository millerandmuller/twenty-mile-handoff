import Foundation
import Network
import Observation

/// Whether the phone has any network path. Airplane mode reads as offline.
@MainActor
@Observable
final class Connectivity {
    private(set) var online = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.online = satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "connectivity"))
    }
}
