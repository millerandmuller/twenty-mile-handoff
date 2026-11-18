import FirebaseAuth
import Foundation
import Observation

/// Sign-in for the unit's demo account. The role comes from the email pattern,
/// the same pattern the Firestore rules enforce (shared/ai-config.json).
@MainActor
@Observable
final class Session {
    private(set) var uid: String?
    private(set) var unitId: String = ""
    var error: String = ""

    private var handle: AuthStateDidChangeListenerHandle?
    private let unitPattern: String

    init(unitPattern: String) {
        self.unitPattern = unitPattern
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            MainActor.assumeIsolated { self?.apply(user) }
        }
    }

    private func apply(_ user: User?) {
        guard let user, let email = user.email, isUnit(email) else {
            uid = nil
            unitId = ""
            return
        }
        uid = user.uid
        unitId = String(email.split(separator: "@").first ?? "").replacingOccurrences(of: "unit-", with: "")
    }

    func isUnit(_ email: String) -> Bool {
        email.range(of: unitPattern, options: .regularExpression) != nil
    }

    func signIn(email: String, password: String, online: Bool) async {
        error = ""
        do {
            let result = try await Auth.auth().signIn(withEmail: email.trimmingCharacters(in: .whitespaces), password: password)
            if !isUnit(result.user.email ?? "") {
                try? Auth.auth().signOut()
                error = "This account is not an ambulance unit."
            }
        } catch {
            self.error = online ? "Email or password is wrong." : "Sign in needs a network once. Connect and try again."
        }
    }

    func signOut() {
        try? Auth.auth().signOut()
    }
}
