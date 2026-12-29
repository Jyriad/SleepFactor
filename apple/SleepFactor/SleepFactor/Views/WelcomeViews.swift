import Auth
import AuthenticationServices
import CryptoKit
import SleepFactorKit
import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var usesEmail = false
    @State private var problem: String?
    @State private var nonce = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer()
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 44))
                .foregroundStyle(.white, Color(light: 0x7FB2EA, dark: 0x7FB2EA))
                .accessibilityHidden(true)
            Text("See what helps you sleep")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text("Note a few habits each day. SleepFactor compares them with your sleep and shows what goes with your better nights.")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.8))
            Spacer()
            VStack(spacing: 12) {
                SignInWithAppleButton(.continue, onRequest: prepareApple, onCompletion: finishApple)
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 52)
                    .clipShape(.capsule)
                WideButton("Continue with Google", action: signInWithGoogle)
                WideButton("Continue with email") { usesEmail = true }
            }
        }
        .padding(24)
        .foregroundStyle(.white)
        .background {
            LinearGradient(
                colors: [Color(light: 0x0B1B33, dark: 0x0B1B33), Color(light: 0x1D4A80, dark: 0x1D4A80)],
                startPoint: .top, endPoint: .bottom
            ).ignoresSafeArea()
        }
        .sheet(isPresented: $usesEmail) { EmailSignInView() }
        .alert("Could not sign in", isPresented: .constant(problem != nil), presenting: problem) { _ in
            Button("OK") { problem = nil }
        } message: { Text($0) }
    }

    private func prepareApple(_ request: ASAuthorizationAppleIDRequest) {
        nonce = UUID().uuidString + UUID().uuidString
        request.requestedScopes = [.fullName, .email]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func finishApple(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.map({ String(decoding: $0, as: UTF8.self) }) else {
                problem = "Apple did not send a sign-in token. Please try again."
                return
            }
            // Apple shares the name only the first time.
            if let name = credential.fullName?.givenName, !name.isEmpty {
                UserDefaults.standard.set(name, forKey: "suggestedName")
            }
            attempt { auth in
                try await auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: token, nonce: nonce))
            }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { problem = error.localizedDescription }
        }
    }

    private func signInWithGoogle() {
        attempt { auth in
            try await auth.signInWithOAuth(provider: .google, redirectTo: Backend.callback) { session in
                session.prefersEphemeralWebBrowserSession = false
            }
        }
    }

    private func attempt(_ work: @escaping @MainActor (AuthClient) async throws -> Session) {
        guard let auth = model.backend?.auth else { return }
        Task {
            do {
                _ = try await work(auth)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                // The person closed the page.
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private struct WideButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).fontWeight(.medium).frame(maxWidth: .infinity).frame(height: 52)
        }
        .background(.white.opacity(0.14), in: .capsule)
    }
}

private struct EmailSignInView: View {
    enum Mode: String, CaseIterable { case signIn = "Sign in", create = "Create account" }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.signIn
    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(mode == .create ? .newPassword : .password)
                } footer: {
                    if let message { Text(message) }
                }
                Section {
                    Button(action: submit) {
                        HStack {
                            Text(mode.rawValue).fontWeight(.semibold)
                            if isWorking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isWorking || !email.contains("@") || password.count < 6)
                    if mode == .signIn {
                        Button("Forgot password?", action: sendReset).disabled(isWorking || !email.contains("@"))
                    }
                }
            }
            .navigationTitle("Email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        attempt { auth in
            if mode == .signIn {
                _ = try await auth.signIn(email: address, password: password)
            } else if try await auth.signUp(email: address, password: password, redirectTo: Backend.callback).session == nil {
                return "Check your email and open the link to finish."
            }
            dismiss()
            return nil
        }
    }

    private func sendReset() {
        attempt { auth in
            try await auth.resetPasswordForEmail(address, redirectTo: Backend.resetCallback)
            return "If there is an account for that address, a link is on its way. Open it on this phone."
        }
    }

    private var address: String { email.trimmingCharacters(in: .whitespaces) }

    private func attempt(_ work: @escaping @MainActor (AuthClient) async throws -> String?) {
        guard let auth = model.backend?.auth else { return }
        isWorking = true
        Task {
            do { message = try await work(auth) } catch { message = error.localizedDescription }
            isWorking = false
        }
    }
}

struct NewPasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("New password", text: $password).textContentType(.newPassword)
                } footer: {
                    Text(message ?? "Use at least 8 characters.")
                }
                Button("Save password") {
                    Task {
                        do {
                            _ = try await model.backend?.auth.update(user: UserAttributes(password: password))
                            dismiss()
                        } catch { message = error.localizedDescription }
                    }
                }
                .disabled(password.count < 8)
            }
            .navigationTitle("Choose a password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
