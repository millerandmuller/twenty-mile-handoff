import SwiftUI

/// Demo-account sign-in. Needs a network once; afterwards the session persists through dead zones.
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Ambulance unit").font(.largeTitle.bold())
            TextField("Email", text: $email)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .textFieldStyle(.roundedBorder)
            Button {
                busy = true
                Task {
                    await app.session.signIn(email: email, password: password, online: app.connectivity.online)
                    busy = false
                }
            } label: {
                Text(busy ? "Signing in" : "Sign in").frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || email.isEmpty || password.isEmpty)
            if !app.session.error.isEmpty {
                Text(app.session.error).foregroundStyle(Color.flagRed)
            }
            Spacer()
        }
        .font(.title3)
        .padding(20)
    }
}
