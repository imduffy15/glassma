import GlassMACore
import SwiftUI

struct OnboardingView: View {
    enum Step: Hashable {
        case server
        case signIn(serverURL: String)
        case glasses
    }

    @Bindable var coordinator: GlassMACoordinator
    @State private var path: [Step] = []

    var body: some View {
        NavigationStack(path: $path) {
            welcome
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .server:
                        ServerStep(coordinator: coordinator) { path.append(.signIn(serverURL: $0)) }
                    case .signIn(let serverURL):
                        SignInView(coordinator: coordinator, serverURL: serverURL) { path = [.glasses] }
                    case .glasses:
                        GlassesSetup(glasses: coordinator.glasses) { coordinator.showsOnboarding = false }
                            .navigationBarBackButtonHidden()
                    }
                }
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Spacer()
            Image("Logo").resizable().scaledToFit().frame(width: 170).accessibilityHidden(true)
                .padding(.bottom, 12)
            Text("GlassMA").font(.largeTitle.bold())
            Text("Your Music Assistant library, on your glasses.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Spacer()
            Button("Get Started") { path.append(.server) }
                .buttonStyle(.primary)
        }
        .padding(24)
        .frame(maxWidth: 480)
    }
}

/// Pick a server found on the network, or type its address.
private struct ServerStep: View {
    let coordinator: GlassMACoordinator
    let onFound: (String) -> Void

    @State private var browser = ServerBrowser()
    @State private var address = ""
    @State private var checking: String?
    @State private var errorMessage: String?
    @State private var confirming: DiscoveredServer?

    var body: some View {
        Form {
            Section {
                ForEach(browser.servers) { server in
                    Button {
                        if server.needsConfirmation { confirming = server } else { check([server.url], label: server.url) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).foregroundStyle(Color.primary)
                                Text(server.url).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if checking == server.url { ProgressView() }
                        }
                    }
                }
                if browser.servers.isEmpty {
                    if browser.isBlocked {
                        Text("Allow Local Network access in Settings to find servers.").foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching…").foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("On your network")
            }

            Section {
                TextField("music.example.com", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.continue)
                    .onSubmit(checkAddress)
                    .accessibilityLabel("Server address")
                Button(action: checkAddress) {
                    HStack {
                        Text("Continue")
                        Spacer()
                        if checking == address && checking != nil { ProgressView() }
                    }
                }
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("Or enter an address")
            } footer: {
                if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            }
        }
        .disabled(checking != nil)
        .navigationTitle("Your Server")
        .alert("Is this your server?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
               presenting: confirming) { server in
            Button("Continue") { check([server.url], label: server.url) }
            Button("Cancel", role: .cancel) {}
        } message: { server in
            Text("\(server.host)\nIt's outside your home network. Only sign in if you recognise the address.")
        }
        .onAppear {
            if address.isEmpty { address = coordinator.settings.serverURL }
            browser.start()
        }
        .onDisappear { browser.stop() }
    }

    private func checkAddress() {
        let candidates = MaURLHelper.candidateURLs(for: address)
        errorMessage = candidates.isEmpty ? "Enter an address that starts with https:// or http://." : nil
        check(candidates, label: address)
    }

    private func check(_ candidates: [String], label: String) {
        guard !candidates.isEmpty, checking == nil else { return }
        checking = label
        errorMessage = nil
        Task {
            defer { checking = nil }
            var firstError: Error?
            for url in candidates {
                let session = coordinator.makeSignInSession(serverURL: url)
                do {
                    try await session.serverInfo()
                    await session.close()
                    onFound(url)
                    return
                } catch {
                    firstError = firstError ?? error
                    await session.close()
                    if ConnectionErrorText.isUntrustedCertificate(error) { break }
                }
            }
            errorMessage = candidates.contains { $0.contains(":8123") }
                ? "Port 8123 is Home Assistant. Music Assistant usually uses 8095."
                : firstError.map(ConnectionErrorText.describe)
            if candidates == ["https://" + address.trimmingCharacters(in: .whitespacesAndNewlines)], let message = errorMessage {
                errorMessage = message + ". If your server doesn't use HTTPS, start the address with http://."
            }
        }
    }
}
