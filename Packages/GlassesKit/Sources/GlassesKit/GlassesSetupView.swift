import SwiftUI

/// Gets the glasses working: finds what is in the way, says it plainly, and offers the one button
/// that fixes it. Moves on by itself as soon as the blocker is gone.
public struct GlassesSetupView: View {
    /// The words that depend on the app.
    public struct AppText: Sendable {
        let appName: String
        let voiceExample: String
        let readyMessage: String

        public init(appName: String, voiceExample: String, readyMessage: String) {
            self.appName = appName
            self.voiceExample = voiceExample
            self.readyMessage = readyMessage
        }
    }

    private let glasses: GlassesManager
    private let text: AppText
    private let onDone: () -> Void

    public init(glasses: GlassesManager, text: AppText, onDone: @escaping () -> Void) {
        self.glasses = glasses
        self.text = text
        self.onDone = onDone
    }

    @Environment(\.openURL) private var openURL
    @State private var isWorking = false

    private var step: GlassesSetupStep { glasses.setupStep }

    public var body: some View {
        let guide = Guide(step, text: text, needsDeveloperMode: GlassesManager.needsDeveloperMode)
        VStack(spacing: 0) {
            checklist.padding(.top, 8)
            Spacer(minLength: 20)
            VStack(spacing: 14) {
                Image(systemName: guide.symbol)
                    .font(.system(size: 60))
                    .foregroundStyle(Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 76)
                    .accessibilityHidden(true)
                Text(guide.title).font(.title2.bold()).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(guide.message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !guide.instructions.isEmpty { instructions(guide.instructions) }
                if guide.isWaiting {
                    ProgressView().padding(.top, 4)
                }
            }
            Spacer(minLength: 20)
            buttons(guide)
        }
        .padding(24)
        .frame(maxWidth: 480)
        .animation(.default, value: step)
        .task { await glasses.keepTryingToConnect() }
        .onChange(of: step) {
            AccessibilityNotification.Announcement(guide.title).post()
        }
    }

    private var checklist: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(["Pair", "Connect", "Companion", "Voice"].enumerated()), id: \.offset) { index, name in
                let done = index < step.stage
                let current = index == step.stage
                VStack(spacing: 6) {
                    Image(systemName: done ? "checkmark.circle.fill" : "\(index + 1).circle\(current ? ".fill" : "")")
                        .font(.title3)
                        .foregroundStyle(done || current ? Color.accentColor : Color(.tertiaryLabel))
                    Text(name)
                        .font(.caption.weight(current ? .semibold : .regular))
                        .foregroundStyle(current ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue(done ? "Done" : current ? "Current step" : "Not started")
            }
        }
    }

    private func instructions(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(line)
                }
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func buttons(_ guide: Guide) -> some View {
        VStack(spacing: 4) {
            if let action = guide.action {
                Button { perform(action) } label: {
                    Text(action.title)
                        .font(.headline)
                        .foregroundStyle(Color(.systemBackground))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isWorking)
            }
            if step == .waitForMetaAI {
                Button("Open Meta AI Again") { perform(.pair) }.frame(minHeight: 44)
            }
            if step != .ready {
                Button("Not Now", action: onDone).frame(minHeight: 44)
            }
        }
    }

    private func perform(_ action: Guide.Action) {
        switch action {
        case .done: onDone()
        case .getMetaAI:
            if let url = URL(string: "https://apps.apple.com/app/id1558240027") { openURL(url) }
        case .pair, .pairAgain: work { await glasses.registerWithMetaAI() }
        case .openAppConnections: glasses.openDATGlassesAppUpdate()
        case .openFirmwareUpdate: glasses.openFirmwareUpdate()
        case .allowMicrophone: work { _ = await glasses.requestMicrophonePermission() }
        case .retry: if glasses.registrationState == .registered { glasses.startSession() } else { perform(.pair) }
        }
    }

    private func work(_ operation: @escaping () async -> Void) {
        isWorking = true
        Task {
            await operation()
            isWorking = false
        }
    }
}

/// Words, picture and button for each step.
private struct Guide {
    enum Action {
        case getMetaAI, pair, pairAgain, openAppConnections, openFirmwareUpdate, allowMicrophone, retry, done

        var title: String {
            switch self {
            case .getMetaAI: "Get Meta AI"
            case .pair: "Open Meta AI"
            case .pairAgain, .retry: "Try Again"
            case .openAppConnections: "Open App Connections"
            case .openFirmwareUpdate: "Update in Meta AI"
            case .allowMicrophone: "Allow Microphone"
            case .done: "Done"
            }
        }
    }

    var symbol = "eyeglasses"
    var title: String
    var message: String
    var instructions: [String] = []
    var isWaiting = false
    var action: Action?

    private static let developerModeSteps = [
        "In Meta AI, open Settings, then App Info.",
        "Tap the version number five times.",
        "Turn on Developer Mode.",
    ]

    init(_ step: GlassesSetupStep, text: GlassesSetupView.AppText, needsDeveloperMode: Bool) {
        switch step {
        case .installMetaAI:
            symbol = "arrow.down.app"
            title = "Install Meta AI"
            message = "Your glasses connect through Meta's app. Install it and pair your glasses there, then come back."
            action = .getMetaAI
        case .pair:
            title = "Pair your glasses"
            message = needsDeveloperMode
                ? "This build of \(text.appName) needs Developer Mode in Meta AI."
                : "Approve \(text.appName) in the Meta AI app."
            instructions = needsDeveloperMode ? Self.developerModeSteps + ["Come back and approve \(text.appName)."] : []
            action = .pair
        case .waitForMetaAI:
            symbol = "hourglass"
            title = "Waiting for Meta AI"
            message = "Approve \(text.appName) there, then come back."
            isWaiting = true
        case .enableDeveloperMode:
            symbol = "exclamationmark.shield"
            title = "Meta AI didn't allow \(text.appName)"
            message = needsDeveloperMode ? "Developer Mode is probably off." : "Check that your glasses are set up in Meta AI."
            instructions = needsDeveloperMode ? Self.developerModeSteps : []
            action = .pairAgain
        case .goOnline:
            symbol = "wifi.slash"
            title = "You're offline"
            message = "Pairing needs an internet connection."
            action = .pairAgain
        case .connectGlasses:
            title = "Put your glasses on"
            message = "Take them out of the case and unfold them. Bluetooth must be on, and they must be connected in Meta AI."
            isWaiting = true
        case .updateFirmware:
            symbol = "arrow.down.circle"
            title = "Update your glasses"
            message = "Their software is too old for \(text.appName)."
            action = .openFirmwareUpdate
        case .updateApp:
            symbol = "arrow.down.app"
            title = "Update \(text.appName)"
            message = "Your glasses need a newer version of this app."
        case .installCompanion:
            symbol = "square.and.arrow.down"
            title = "Finish setup on your glasses"
            message = "Meta's companion for \(text.appName) isn't running on your glasses yet."
            instructions = [
                "Open App Connections in Meta AI.",
                "Choose \(text.appName) and install or update what it offers.",
                "Keep your glasses on and nearby until it finishes.",
            ]
            action = .openAppConnections
        case .updateCompanion:
            symbol = "arrow.triangle.2.circlepath"
            title = "Update the glasses companion"
            message = "Meta's companion for \(text.appName) on your glasses is out of date."
            instructions = [
                "Open App Connections in Meta AI.",
                "Choose \(text.appName) and update it.",
                "Keep your glasses on and nearby until it finishes.",
            ]
            action = .openAppConnections
        case .wearGlasses:
            title = "Put your glasses on"
            message = "They only connect while you're wearing them."
            isWaiting = true
        case .coolDown:
            symbol = "thermometer.high"
            title = "Your glasses are too hot"
            message = "Let them cool down for a few minutes."
            isWaiting = true
        case .charge:
            symbol = "battery.25percent"
            title = "Charge your glasses"
            message = "The battery is too low to connect."
        case .connecting:
            title = "Connecting"
            message = "Checking your glasses."
            isWaiting = true
        case .allowMicrophone:
            symbol = "mic"
            title = "Use your voice"
            message = "Let \(text.appName) use the microphone on your glasses for commands like “\(text.voiceExample)”."
            action = .allowMicrophone
        case .ready:
            symbol = "checkmark.circle.fill"
            title = "Your glasses are ready"
            message = text.readyMessage
            action = .done
        case .failed(let reason):
            symbol = "exclamationmark.triangle"
            title = "That didn't work"
            message = reason
            action = .retry
        }
    }
}
