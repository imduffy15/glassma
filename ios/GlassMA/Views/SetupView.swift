import GlassMACore
import MWDATCore
import SwiftUI

struct SetupView: View {
    @Bindable var coordinator: GlassMACoordinator

    @State private var serverURL: String = ""
    @State private var sendspinURL: String = ""
    @State private var playerName: String = ""
    @State private var authToken: String = ""
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var signingIn: Bool = false
    @State private var mockSpeechText: String = "play Daft Punk"
    @State private var initializedFields = false

    var body: some View {
        Form {
            Section("Music Assistant Server") {
                Text(connectionStatusText)
                    .font(.caption)
                    .foregroundStyle(connectionStatusColor)

                TextField("Server URL (e.g. http://192.168.20.235:8095)", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                TextField("Sendspin URL (e.g. ws://192.168.20.235:8927/sendspin)", text: $sendspinURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                TextField("Glasses Player Name", text: $playerName)

                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)

                Button(signingIn ? "Signing In…" : "Sign In & Create Long-Lived Token") {
                    Task {
                        signingIn = true
                        if await coordinator.loginWithPassword(serverURL: serverURL, username: username, password: password) {
                            authToken = coordinator.settings.authToken
                            password = ""
                        }
                        signingIn = false
                    }
                }
                .disabled(signingIn || username.isEmpty || password.isEmpty)

                SecureField("Or Paste Long-Lived Access Token", text: $authToken)

                Button("Save & Connect") {
                    coordinator.saveSettingsAndConnect(
                        serverURL: serverURL,
                        authToken: authToken,
                        sendspinURL: sendspinURL,
                        playerName: playerName
                    )
                }
            }

            Section("Meta Ray-Ban Gen 2 (Wearables DAT)") {
                LabeledContent("Registration", value: String(describing: coordinator.wearables.registrationState))
                LabeledContent("Session", value: String(describing: coordinator.wearables.sessionState))

                if let err = coordinator.wearables.lastError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }

                if coordinator.wearables.registrationState != .registered {
                    Button("Register with Meta AI") {
                        Task { await coordinator.wearables.registerWithMetaAI() }
                    }
                } else {
                    Button("Start Glasses Session") { coordinator.wearables.startSession() }
                    Button("Unregister from Meta AI", role: .destructive) {
                        Task { await coordinator.wearables.unregisterFromMetaAI() }
                    }
                }

                Button(coordinator.wearables.microphonePermissionGranted ? "Glasses Mic Granted" : "Grant Glasses Microphone") {
                    Task { _ = await coordinator.wearables.requestMicrophonePermission() }
                }

                if coordinator.wearables.requiresFirmwareUpdate {
                    Button("Update Glasses Firmware in Meta AI") {
                        coordinator.wearables.openFirmwareUpdate()
                    }
                }
                if coordinator.wearables.requiresDATAppUpdate {
                    Button("Update Meta DAT Glasses App") {
                        coordinator.wearables.openDATGlassesAppUpdate()
                    }
                }

                ForEach(coordinator.wearables.devices) { dev in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(dev.name).font(.subheadline)
                            Text("\(dev.modelLabel) · \(String(describing: dev.linkState))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if coordinator.wearables.selectedDeviceId == dev.identifier {
                            Image(systemName: "checkmark").foregroundStyle(.cyan)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { coordinator.wearables.selectedDeviceId = dev.identifier }
                }
            }

            Section("Behavior & Multi-Room Sync") {
                Toggle("Auto-connect Sendspin on launch", isOn: Binding(
                    get: { coordinator.settings.autoConnectSendspin },
                    set: { v in coordinator.updateBehavior { $0.autoConnectSendspin = v } }
                ))
                Toggle("Auto-pause when Bluetooth disconnects", isOn: Binding(
                    get: { coordinator.settings.autoPauseOnDisconnect },
                    set: { v in coordinator.updateBehavior { $0.autoPauseOnDisconnect = v } }
                ))
                Toggle("Spoken voice feedback in glasses (TTS)", isOn: Binding(
                    get: { coordinator.settings.voiceFeedbackEnabled },
                    set: { v in coordinator.updateBehavior { $0.voiceFeedbackEnabled = v } }
                ))
                Toggle("Announce track titles on change", isOn: Binding(
                    get: { coordinator.settings.announceTrackChanges },
                    set: { v in coordinator.updateBehavior { $0.announceTrackChanges = v } }
                ))

                VStack(alignment: .leading) {
                    Text("Bluetooth A2DP Sync Offset: \(coordinator.settings.bluetoothSyncDelayMs) ms")
                        .font(.subheadline)
                    Slider(
                        value: Binding(
                            get: { Double(coordinator.settings.bluetoothSyncDelayMs) },
                            set: { v in coordinator.updateBehavior { $0.bluetoothSyncDelayMs = Int(v) } }
                        ),
                        in: -200...500,
                        step: 10
                    )
                }
            }

            #if DEBUG
            Section("MockDeviceKit Simulator (Debug)") {
                if let msg = coordinator.wearables.mockStatusMessage {
                    Text(msg).font(.caption).foregroundStyle(.purple)
                }
                if !coordinator.wearables.mockEnabled {
                    Button("Pair Mock Ray-Ban Meta") {
                        coordinator.wearables.pairMockRayBanMeta()
                        coordinator.wearables.startSession()
                    }
                } else {
                    Button("Disable MockDeviceKit", role: .destructive) {
                        coordinator.wearables.disableMockDevice()
                    }
                    HStack {
                        Button(coordinator.wearables.mockDonned ? "Sim Doff" : "Sim Don") {
                            coordinator.wearables.toggleMockDon()
                        }
                        Button(coordinator.wearables.mockFolded ? "Sim Unfold" : "Sim Fold") {
                            coordinator.wearables.toggleMockFold()
                        }
                    }
                    .buttonStyle(.bordered)

                    HStack {
                        Button("Tap") { coordinator.wearables.mockSelectTap() }
                        Button("Next") { coordinator.wearables.mockSwipeNext() }
                        Button("Prev") { coordinator.wearables.mockSwipePrevious() }
                        Button("Vol+") { coordinator.wearables.mockVolumeUp() }
                        Button("Vol-") { coordinator.wearables.mockVolumeDown() }
                    }
                    .buttonStyle(.bordered)

                    Button("Simulate \"Hey Meta\" Launch") {
                        coordinator.wearables.mockHeyMetaLaunch()
                    }

                    TextField("Mock Speech Transcript", text: $mockSpeechText)
                    Button("Inject Mock Glasses Speech") {
                        coordinator.wearables.startVoiceListening()
                        coordinator.wearables.mockSpeechTranscript(mockSpeechText)
                    }
                }
            }
            #endif
        }
        .navigationTitle("Setup")
        .onAppear {
            if !initializedFields {
                serverURL = coordinator.settings.serverURL
                sendspinURL = coordinator.settings.sendspinURL
                playerName = coordinator.settings.playerName
                authToken = coordinator.settings.authToken
                initializedFields = true
            }
        }
    }

    private var connectionStatusText: String {
        switch coordinator.maSnapshot.connectionState {
        case .connected(let info):
            "Connected to \(info.name) (v\(info.serverVersion), schema \(info.schemaVersion))"
        case .connecting: "Connecting…"
        case .authenticating: "Authenticating…"
        case .error(let msg, _): "Error: \(msg)"
        case .disconnected: "Disconnected"
        }
    }

    private var connectionStatusColor: Color {
        switch coordinator.maSnapshot.connectionState {
        case .connected: .green
        case .error: .red
        default: .secondary
        }
    }
}
