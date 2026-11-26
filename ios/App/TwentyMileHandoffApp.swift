import FirebaseAppCheck
import FirebaseCore
import FirebaseFirestore
import SwiftUI

/// Release builds attest with App Attest; debug builds use a debug token registered in the console.
final class HandoffAppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG
            return AppCheckDebugProvider(app: app)
        #else
            return AppAttestProvider(app: app)
        #endif
    }
}

@main
struct TwentyMileHandoffApp: App {
    @State private var model: AppModel

    init() {
        AppCheck.setAppCheckProviderFactory(HandoffAppCheckFactory())
        FirebaseApp.configure()
        // Offline persistence: alerts written in the dead zone survive a relaunch and sync on reconnect.
        let settings = FirestoreSettings()
        settings.cacheSettings = PersistentCacheSettings()
        Firestore.firestore().settings = settings
        _model = State(initialValue: AppModel())
        #if DEBUG
            if MeasureRun.requestedRuns > 0 { Task { await MeasureRun.run() } }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}
