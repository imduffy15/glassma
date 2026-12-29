import GlassMACore
import MWDATCore
import SwiftUI

struct NowPlayingView: View {
    @Bindable var coordinator: GlassMACoordinator
    let onOpenSetup: () -> Void
    let onOpenPlayers: () -> Void

    @State private var typedCommand: String = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                glassesStatusCard
                if case .error(_, let authRequired) = coordinator.maSnapshot.connectionState, authRequired {
                    authReminderBanner
                }
                nowPlayingCard
                voiceControlCard
            }
            .padding()
        }
        .navigationTitle("GlassMA")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var glassesStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "eyeglasses")
                    .font(.title2)
                    .foregroundStyle(.cyan)
                    .frame(width: 42, height: 42)
                    .background(Color.cyan.opacity(0.15), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(coordinator.wearables.primaryDevice?.name ?? "Ray-Ban Meta Gen 2")
                        .font(.headline)
                        .lineLimit(1)
                    Text("DAT: \(String(describing: coordinator.wearables.sessionState)) · \(coordinator.audioStatus.activeRouteName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if coordinator.wearables.registrationState != .registered {
                    Button("Pair Meta AI", action: onOpenSetup)
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                } else if coordinator.wearables.sessionState != .started {
                    Button("Connect Glasses") { coordinator.wearables.startSession() }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                } else {
                    Button("End Session") { coordinator.wearables.stopSession() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                }

                if coordinator.sendspinState.status == .connected {
                    Button("Stream Here") { coordinator.transferToGlasses() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                } else {
                    Button("Join Sendspin") { coordinator.connectSendspin() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 6) {
                if coordinator.wearables.inputsAvailable {
                    TagBadge(text: "Temple Inputs Ready")
                }
                if coordinator.sendspinState.clockSynced {
                    TagBadge(text: String(format: "Sync %.1f ms", coordinator.sendspinState.rttMs))
                }
                if coordinator.audioStatus.isRayBanAudioActive {
                    TagBadge(text: "A2DP Ray-Ban")
                }
            }

            if let input = coordinator.wearables.lastInputLabel {
                Text("Last gesture: \(input)")
                    .font(.caption)
                    .foregroundStyle(.cyan)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private var authReminderBanner: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign in to Music Assistant")
                    .font(.subheadline.weight(.semibold))
                Text("Connect your server in Setup to browse library & rooms.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Setup", action: onOpenSetup)
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
    }

    private var nowPlayingCard: some View {
        let np = coordinator.nowPlaying
        return VStack(spacing: 14) {
            HStack {
                Button(action: onOpenPlayers) {
                    Label(np?.playerName ?? coordinator.sendspinState.playerName, systemImage: "arrow.left.arrow.right")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                Spacer()
                if coordinator.sendspinState.isStreamingAudio {
                    TagBadge(text: "LIVE PCM")
                }
            }

            Group {
                if let artStr = np?.artworkUrl, let url = URL(string: artStr) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        artworkPlaceholder
                    }
                } else {
                    artworkPlaceholder
                }
            }
            .frame(width: 230, height: 230)
            .clipShape(RoundedRectangle(cornerRadius: 20))

            VStack(spacing: 4) {
                Text(np?.title ?? "Nothing Playing")
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                let subtitle = [np?.artist, np?.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                Text(subtitle.isEmpty ? "Pick a track in Library or speak a command" : subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 24) {
                Button { coordinator.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .foregroundStyle(np?.shuffleEnabled == true ? Color.cyan : Color.secondary)
                }
                Button { coordinator.previousTrack() } label: {
                    Image(systemName: "backward.fill").font(.title2)
                }
                Button { coordinator.togglePlayPause() } label: {
                    Image(systemName: np?.isPlaying == true ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(.cyan)
                }
                Button { coordinator.nextTrack() } label: {
                    Image(systemName: "forward.fill").font(.title2)
                }
                Button { coordinator.cycleRepeat() } label: {
                    let rep = np?.repeatMode.lowercased() ?? "off"
                    Image(systemName: rep == "one" ? "repeat.1" : "repeat")
                        .foregroundStyle(rep != "off" ? Color.cyan : Color.secondary)
                }
            }

            let vol = Double(np?.volume ?? coordinator.sendspinState.volume)
            let muted = np?.muted ?? coordinator.sendspinState.muted
            HStack(spacing: 10) {
                Button { coordinator.setMute(!muted) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(muted ? Color.secondary : Color.cyan)
                }
                Slider(
                    value: Binding(
                        get: { vol },
                        set: { coordinator.setVolume(Int($0)) }
                    ),
                    in: 0...100
                )
                Text("\(Int(vol))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .padding(18)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
    }

    private var artworkPlaceholder: some View {
        ZStack {
            LinearGradient(colors: [.cyan.opacity(0.25), .purple.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note")
                .font(.system(size: 64))
                .foregroundStyle(.cyan.opacity(0.8))
        }
    }

    private var voiceControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hands-Free Voice Control")
                .font(.headline)
            Text("Try \"Play Daft Punk\", \"What's playing\", \"Volume 60\", or \"Transfer to Living Room\".")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                coordinator.triggerGlassesVoiceListening()
            } label: {
                Label(
                    coordinator.wearables.isListeningForSpeech ? "Listening on Glasses… Tap to Stop" : "Listen on Ray-Ban Microphone",
                    systemImage: coordinator.wearables.isListeningForSpeech ? "mic.slash.fill" : "mic.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(coordinator.wearables.isListeningForSpeech ? .purple : .cyan)

            if !coordinator.wearables.partialTranscript.isEmpty {
                Text("Hearing: \"\(coordinator.wearables.partialTranscript)\"")
                    .font(.subheadline)
                    .foregroundStyle(.purple)
            }
            if let status = coordinator.lastVoiceStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.green)
            }

            HStack {
                TextField("Or type a voice command…", text: $typedCommand)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(runTypedCommand)
                Button(action: runTypedCommand) {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.bordered)
                .disabled(typedCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func runTypedCommand() {
        let trimmed = typedCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coordinator.executeVoiceTranscript(trimmed)
        typedCommand = ""
    }
}

private struct TagBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.cyan)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }
}
