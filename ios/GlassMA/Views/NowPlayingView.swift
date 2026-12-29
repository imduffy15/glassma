import GlassMACore
import SwiftUI

struct NowPlayingView: View {
    @Bindable var coordinator: GlassMACoordinator

    @State private var showsPlayers = false
    @State private var showsGlasses = false
    @State private var scrubPosition: Double?
    @State private var volumeDraft: Double?

    private var track: MaNowPlaying? {
        coordinator.nowPlaying.flatMap { $0.title == "Nothing Playing" ? nil : $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)
            Artwork(url: track?.artworkUrl, cornerRadius: 16)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 420)
                .shadow(color: .black.opacity(track == nil ? 0 : 0.25), radius: 20, y: 10)
            Spacer(minLength: 20)
            titles
            progress.padding(.top, 16)
            transport.padding(.top, 8)
            volume.padding(.top, 16)
            Spacer(minLength: 16)
            footer
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Image("Logo").resizable().scaledToFit().frame(height: 22).accessibilityLabel("GlassMA")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if coordinator.glasses.setupStep == .ready { showsGlasses = true } else { coordinator.showsGlassesSetup = true }
                } label: {
                    Image(systemName: "eyeglasses")
                        .foregroundStyle(coordinator.glasses.isActive ? Color.accentColor : .secondary)
                }
                .accessibilityLabel("Glasses")
                .accessibilityValue(coordinator.glasses.statusLabel)
            }
        }
        .sheet(isPresented: $showsPlayers) {
            NavigationStack {
                PlayersView(coordinator: coordinator)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { doneButton { showsPlayers = false } }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsGlasses) {
            NavigationStack {
                GlassesSettingsView(coordinator: coordinator)
                    .toolbar { doneButton { showsGlasses = false } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func doneButton(_ action: @escaping () -> Void) -> some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done", action: action) }
    }

    private var titles: some View {
        VStack(spacing: 4) {
            Text(track?.title ?? "Nothing playing")
                .font(.title2.weight(.bold))
                .lineLimit(1)
            Text(track?.artist ?? "Pick something from your library")
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let duration = Double(track?.durationSeconds ?? 0)
            let position = scrubPosition ?? elapsed(at: context.date, limit: duration)
            VStack(spacing: 2) {
                Slider(
                    value: Binding(get: { min(position, max(duration, 1)) }, set: { scrubPosition = $0 }),
                    in: 0...max(duration, 1)
                ) { editing in
                    if !editing, let target = scrubPosition {
                        coordinator.seek(to: Int(target))
                        scrubPosition = nil
                    }
                }
                .accessibilityLabel("Position")
                .accessibilityValue(Self.time(position))
                HStack {
                    Text(Self.time(position))
                    Spacer()
                    Text(Self.time(duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            .disabled(duration == 0)
            .opacity(duration == 0 ? 0.4 : 1)
        }
    }

    private func elapsed(at date: Date, limit: Double) -> Double {
        guard let track else { return 0 }
        let since = track.isPlaying ? max(0, date.timeIntervalSince(coordinator.elapsedMeasuredAt)) : 0
        return min(track.elapsedSeconds + since, limit)
    }

    private static func time(_ seconds: Double) -> String {
        Duration.seconds(Int(seconds)).formatted(.time(pattern: .minuteSecond))
    }

    private var transport: some View {
        HStack {
            toggle("shuffle", "Shuffle", isOn: track?.shuffleEnabled == true, action: coordinator.toggleShuffle)
            Spacer()
            control("backward.fill", "Previous", size: 26, action: coordinator.previousTrack)
            Spacer()
            control(track?.isPlaying == true ? "pause.circle.fill" : "play.circle.fill",
                    track?.isPlaying == true ? "Pause" : "Play", size: 66, action: coordinator.togglePlayPause)
                .foregroundStyle(Color.accentColor)
            Spacer()
            control("forward.fill", "Next", size: 26, action: coordinator.nextTrack)
            Spacer()
            let mode = track?.repeatMode.lowercased() ?? "off"
            toggle(mode == "one" ? "repeat.1" : "repeat", "Repeat", isOn: mode != "off", action: coordinator.cycleRepeat)
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .opacity(track == nil ? 0.4 : 1)
    }

    private func control(_ symbol: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(label)
    }

    private func toggle(_ symbol: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private var volume: some View {
        let level = volumeDraft ?? Double(coordinator.nowPlaying?.volume ?? coordinator.sendspinState.volume)
        let muted = coordinator.nowPlaying?.muted ?? coordinator.sendspinState.muted
        return HStack(spacing: 12) {
            Button { coordinator.setMute(!muted) } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.fill").frame(width: 28, height: 44)
            }
            .accessibilityLabel(muted ? "Unmute" : "Mute")
            Slider(value: Binding(get: { level }, set: { volumeDraft = $0 }), in: 0...100) { editing in
                if !editing, let target = volumeDraft {
                    coordinator.setVolume(Int(target))
                    volumeDraft = nil
                }
            }
            .accessibilityLabel("Volume")
            Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack {
            Button { showsPlayers = true } label: {
                Label(coordinator.nowPlaying?.playerName ?? "Choose a player", systemImage: "hifispeaker.fill")
                    .lineLimit(1)
            }
            .accessibilityHint("Chooses where music plays")
            Spacer()
            Button { coordinator.triggerGlassesVoiceListening() } label: {
                if coordinator.glasses.isListeningForSpeech {
                    Label(coordinator.glasses.partialTranscript.isEmpty ? "Listening…" : coordinator.glasses.partialTranscript,
                          systemImage: "waveform")
                        .symbolEffect(.variableColor.iterative)
                        .lineLimit(1)
                } else {
                    Label("Speak", systemImage: "mic.fill")
                }
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}
