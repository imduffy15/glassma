import GlassMACore
import SwiftUI

struct SettingsView: View {
    @Bindable var coordinator: GlassMACoordinator

    var body: some View {
        List {
            Section {
                NavigationLink { ServerSettingsView(coordinator: coordinator) } label: {
                    SettingsRow(title: "Server", symbol: "music.note.house.fill", color: .blue,
                                value: coordinator.serverStatus.shortLabel)
                }
                NavigationLink { GlassesSettingsView(coordinator: coordinator) } label: {
                    SettingsRow(title: "Glasses", symbol: "eyeglasses", color: .orange,
                                value: coordinator.glasses.statusLabel)
                }
            }
            Section {
                NavigationLink { PlaybackSettingsView(coordinator: coordinator) } label: {
                    SettingsRow(title: "Playback", symbol: "speaker.wave.2.fill", color: .pink)
                }
                NavigationLink { ControlsView() } label: {
                    SettingsRow(title: "Gestures & Voice", symbol: "hand.tap.fill", color: .green)
                }
            }
            Section {
                NavigationLink { AboutView() } label: {
                    SettingsRow(title: "About", symbol: "info", color: .gray)
                }
            }
            #if MOCK_DEVICE
            Section("Development") {
                NavigationLink { SimulatorView(coordinator: coordinator) } label: {
                    SettingsRow(title: "Simulated Glasses", symbol: "hammer.fill", color: .indigo)
                }
            }
            #endif
        }
        .navigationTitle("Settings")
    }
}

struct ServerSettingsView: View {
    @Bindable var coordinator: GlassMACoordinator
    @State private var confirmsSignOut = false
    @State private var showsSignIn = false

    var body: some View {
        List {
            Section {
                if case .connected(let info) = coordinator.serverStatus {
                    LabeledContent("Name", value: info.name)
                    LabeledContent("Version", value: info.serverVersion)
                }
                LabeledContent("Address") {
                    Text(coordinator.settings.serverURL).lineLimit(1).truncationMode(.middle)
                }
                LabeledContent("Status", value: coordinator.serverStatus.shortLabel)
            } footer: {
                if let problem = coordinator.serverStatus.problem { Text(problem) }
            }
            Section {
                NavigationLink("Advanced") { AdvancedSettingsView(coordinator: coordinator) }
            }
            Section {
                if coordinator.serverStatus.needsSignIn {
                    Button("Sign In") { showsSignIn = true }
                } else if !coordinator.serverStatus.isConnected {
                    Button("Reconnect") { coordinator.retryConnection() }
                }
                Button("Sign Out", role: .destructive) { confirmsSignOut = true }
                    .confirmationDialog("Sign out of this server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button("Sign Out", role: .destructive) { coordinator.signOut() }
                    }
            }
        }
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsSignIn) { SignInSheet(coordinator: coordinator) }
    }
}

private struct AdvancedSettingsView: View {
    let coordinator: GlassMACoordinator
    @State private var playerName: String
    @State private var sendspinURL: String

    init(coordinator: GlassMACoordinator) {
        self.coordinator = coordinator
        _playerName = State(initialValue: coordinator.settings.playerName)
        _sendspinURL = State(initialValue: coordinator.settings.sendspinURL)
    }

    var body: some View {
        Form {
            Section {
                TextField(GlassMASettings.defaultPlayerName, text: $playerName)
            } header: {
                Text("Player name")
            } footer: {
                Text("How your glasses appear in Music Assistant.")
            }
            Section {
                TextField("Automatic", text: $sendspinURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } header: {
                Text("Sendspin address")
            } footer: {
                Text("Leave empty unless your setup needs a custom one.")
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            let name = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = sendspinURL.trimmingCharacters(in: .whitespacesAndNewlines)
            coordinator.updateSettings {
                $0.playerName = name.isEmpty ? GlassMASettings.defaultPlayerName : name
                $0.sendspinURL = url
            }
        }
    }
}

struct PlaybackSettingsView: View {
    @Bindable var coordinator: GlassMACoordinator

    var body: some View {
        List {
            Section {
                toggle("Play on Glasses", \.autoConnectSendspin)
                toggle("Pause When Disconnected", \.autoPauseOnDisconnect)
            } footer: {
                Text("Makes your glasses a player in Music Assistant.")
            }
            Section("Spoken feedback") {
                toggle("Voice Replies", \.voiceFeedbackEnabled)
                toggle("Announce Tracks", \.announceTrackChanges)
            }
            Section {
                LabeledContent("Delay", value: "\(coordinator.settings.bluetoothSyncDelayMs) ms")
                Slider(
                    value: Binding(
                        get: { Double(coordinator.settings.bluetoothSyncDelayMs) },
                        set: { value in coordinator.updateSettings { $0.bluetoothSyncDelayMs = Int(value) } }
                    ),
                    in: -200...500,
                    step: 10
                )
                .accessibilityLabel("Delay")
            } header: {
                Text("Sync")
            } footer: {
                Text("Adjust if your glasses are out of step with other speakers.")
            }
        }
        .navigationTitle("Playback")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<GlassMASettings, Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { coordinator.settings[keyPath: key] },
            set: { value in coordinator.updateSettings { $0[keyPath: key] = value } }
        ))
    }
}

struct ControlsView: View {
    var body: some View {
        List {
            Section("Gestures") {
                LabeledContent("Tap", value: "Play or pause")
                LabeledContent("Swipe forward", value: "Next")
                LabeledContent("Swipe back", value: "Previous")
                LabeledContent("Slide", value: "Volume")
                LabeledContent("Capture button", value: "Voice")
            }
            Section("Things to say") {
                ForEach([
                    "Play Daft Punk", "Play chill jazz radio", "What's playing?", "Volume 60",
                    "Transfer to kitchen", "Group with living room",
                ], id: \.self) { Text("“\($0)”") }
            }
        }
        .navigationTitle("Gestures & Voice")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutView: View {
    private static let repository = "https://github.com/imduffy15/glassma"

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image("Logo").resizable().scaledToFit().frame(width: 110).accessibilityHidden(true)
                    Text("GlassMA").font(.title2.bold())
                    Text(version).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                link("Privacy Policy", "\(Self.repository)/blob/main/docs/PRIVACY.md")
                link("Terms", "\(Self.repository)/blob/main/docs/TERMS.md")
                link("Report a Problem", "\(Self.repository)/issues")
                link("Source Code", Self.repository)
            } footer: {
                Text("An independent open source app. Not affiliated with Meta, EssilorLuxottica, Music Assistant or Home Assistant.")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func link(_ title: String, _ address: String) -> some View {
        if let url = URL(string: address) { Link(title, destination: url) }
    }
}
