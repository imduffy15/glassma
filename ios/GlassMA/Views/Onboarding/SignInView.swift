import AuthenticationServices
import GlassMACore
import SwiftUI

/// Signs in to one server. Home Assistant comes first when the server offers it.
struct SignInView: View {
    let coordinator: GlassMACoordinator
    let serverURL: String
    let onSignedIn: () -> Void

    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var session: SignInSession?
    @State private var providers: [MaAuthProvider]?
    @State private var username = ""
    @State private var password = ""
    @State private var token = ""
    @State private var showsPassword = false
    @State private var showsToken = false
    @State private var isBusy = false
    @State private var errorMessage: String?

    private var browserProviders: [MaAuthProvider] { providers?.filter(\.requiresRedirect) ?? [] }

    private var destination: String {
        let host = URLComponents(string: serverURL)?.host ?? serverURL
        return serverURL.hasPrefix("https://") ? host : "\(host) · This connection isn't encrypted."
    }

    var body: some View {
        Form {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    if providers == nil {
                        Button("Try Again") { Task { await loadProviders() } }
                    }
                }
            }

            if providers == nil && errorMessage == nil {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }

            if !browserProviders.isEmpty {
                Section {
                    ForEach(browserProviders) { provider in
                        Button { signIn(with: provider) } label: {
                            Label("Continue with \(provider.displayName)",
                                  systemImage: provider.isHomeAssistant ? "house.fill" : "globe")
                        }
                        .buttonStyle(.primary)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            }

            if providers != nil {
                Section {
                    DisclosureGroup("Username and password", isExpanded: $showsPassword) {
                        TextField("Username", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .onSubmit(signInWithPassword)
                        Button("Sign In", action: signInWithPassword)
                            .disabled(username.isEmpty || password.isEmpty)
                    }
                    DisclosureGroup("Access token", isExpanded: $showsToken) {
                        SecureField("Token", text: $token).onSubmit(signInWithToken)
                        Button("Use Token", action: signInWithToken)
                            .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } footer: {
                    Text(destination)
                }
            }
        }
        .disabled(isBusy)
        .overlay { if isBusy { ProgressView().controlSize(.large) } }
        .navigationTitle("Sign In")
        .task { if providers == nil { await loadProviders() } }
        .onDisappear { Task { [session] in await session?.close() } }
    }

    private func loadProviders() async {
        errorMessage = nil
        let session = session ?? coordinator.makeSignInSession(serverURL: serverURL)
        self.session = session
        do {
            let found = try await session.providers()
            providers = found
            showsPassword = !found.contains(where: \.requiresRedirect)
        } catch {
            errorMessage = ConnectionErrorText.describe(error)
        }
    }

    private func signIn(with provider: MaAuthProvider) {
        run { session in
            let pending = try await session.beginBrowserSignIn(provider)
            // Shares Safari's cookies, so someone already signed in to Home Assistant just approves.
            let callback = try await webAuthenticationSession.authenticate(
                using: pending.authorizationURL, callbackURLScheme: SignInSession.callbackScheme)
            return try await session.finishBrowserSignIn(
                pending, callback: callback, deviceName: GlassMACoordinator.deviceName)
        }
    }

    private func signInWithPassword() {
        guard !username.isEmpty, !password.isEmpty else { return }
        run { session in
            try await session.signIn(username: username, password: password, deviceName: GlassMACoordinator.deviceName)
        }
    }

    private func signInWithToken() {
        let pasted = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty else { return }
        run(isLongLived: true) { _ in pasted }
    }

    private func run(isLongLived: Bool = false, _ obtainToken: @escaping (SignInSession) async throws -> String) {
        guard let session, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                var token = try await obtainToken(session)
                if !isLongLived {
                    // Best effort: the session token works too, it just lapses when unused.
                    token = (try? await session.longLivedToken(from: token, name: GlassMACoordinator.deviceName)) ?? token
                }
                try await coordinator.completeSignIn(serverURL: serverURL, token: token)
                password = ""
                onSignedIn()
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                // Closing the browser is a choice, not a failure.
            } catch {
                errorMessage = ConnectionErrorText.describe(error)
            }
        }
    }
}

/// Signs back in to the saved server.
struct SignInSheet: View {
    let coordinator: GlassMACoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SignInView(coordinator: coordinator, serverURL: coordinator.settings.serverURL) { dismiss() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
        }
    }
}
