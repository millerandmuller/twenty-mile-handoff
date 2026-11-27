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

#if DEBUG
    /// Debug builds only. Stores the App Check debug token that is registered in the Firebase console on this
    /// device, so a normal start (from the home screen, without the measurement script) can reach the cloud.
    /// Started once by ios/scripts/store-appcheck-token.sh with the launch argument -storeAppCheckDebugToken and
    /// the token in the environment variable STORE_APPCHECK_DEBUG_TOKEN; the app stores it and exits. Nothing prints it.
    ///
    /// This depends on an internal detail of the App Check debug provider in Firebase Apple SDK 12.19.3
    /// (AppCheckCore, GACAppCheckDebugProvider.m): it reads a previously stored token from the standard user
    /// defaults under the key "GACAppCheckDebugToken". If the SDK version changes, check that key again.
    enum DebugTokenStore {
        static let sdkKey = "GACAppCheckDebugToken"

        static func storeIfRequested() {
            guard ProcessInfo.processInfo.arguments.contains("-storeAppCheckDebugToken") else { return }
            setvbuf(stdout, nil, _IONBF, 0)
            let token = (ProcessInfo.processInfo.environment["STORE_APPCHECK_DEBUG_TOKEN"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                print("APPCHECK TOKEN MISSING")
                exit(1)
            }
            UserDefaults.standard.set(token, forKey: sdkKey)
            UserDefaults.standard.synchronize()
            print(UserDefaults.standard.string(forKey: sdkKey) == token ? "APPCHECK TOKEN STORED" : "APPCHECK TOKEN NOT STORED")
            exit(0)
        }
    }
#endif

@main
struct TwentyMileHandoffApp: App {
    @State private var model: AppModel

    init() {
        #if DEBUG
            DebugTokenStore.storeIfRequested()
        #endif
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
