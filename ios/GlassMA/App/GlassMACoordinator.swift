import Foundation
import GlassesKit
import GlassMACore
import Network
import Observation
import UIKit

@Observable
@MainActor
final class GlassMACoordinator {
    let settingsStore = SettingsStore()
    let clockSync = ClockSync()
    let musicAssistant: MusicAssistantClient
    let sendspin: SendspinClient
    let audioEngine: SendspinAudioEngine
    let glasses: GlassesManager

    var settings: GlassMASettings
    var maSnapshot = MusicAssistantSnapshot()
    var sendspinState = SendspinState()
    var audioStatus = AudioOutputStatus()
    var nowPlaying: MaNowPlaying?
    /// When `nowPlaying.elapsedSeconds` was measured, so the UI can tick between server updates.
    var elapsedMeasuredAt = Date()
    var showsOnboarding: Bool
    var showsGlassesSetup = false

    var searchResults: MaSearchResults?
    var searchLoading: Bool = false
    var libraryItems: [MaMediaItem] = []
    var libraryLoading: Bool = false
    var lastVoiceStatus: String?
    var toastMessage: String?

    @ObservationIgnored private var maObserverTask: Task<Void, Never>?
    @ObservationIgnored private var sendspinObserverTask: Task<Void, Never>?
    @ObservationIgnored private var lastAnnouncedTitle: String?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()

    init() {
        let loaded = settingsStore.load()
        self.settings = loaded
        self.showsOnboarding = !loaded.isSignedIn
        let wsFactory = URLSessionWebSocketFactory()
        self.musicAssistant = MusicAssistantClient(wsFactory: wsFactory)
        self.sendspin = SendspinClient(wsFactory: wsFactory, clockSync: clockSync)
        self.audioEngine = SendspinAudioEngine(clockSync: clockSync)
        self.glasses = GlassesManager()
        self.audioStatus = audioEngine.currentOutputStatus()

        wireCallbacks()
        startObservers()
        connectSavedServer()
    }

    private func wireCallbacks() {
        audioEngine.onRouteChanged = { [weak self] status, disconnected in
            guard let self else { return }
            self.audioStatus = status
            if disconnected && self.settings.autoPauseOnDisconnect && self.nowPlaying?.isPlaying == true {
                self.pause()
                self.showToast("Paused. Glasses disconnected")
            }
        }

        audioEngine.onRemoteCommand = { [weak self] action in
            guard let self else { return }
            switch action {
            case .play: self.play()
            case .pause: self.pause()
            case .togglePlayPause: self.togglePlayPause()
            case .nextTrack: self.nextTrack()
            case .previousTrack: self.previousTrack()
            case .seek(let seconds): self.seek(to: Int(seconds))
            }
        }

        glasses.onEvent = { [weak self] event in
            self?.handleGlassesEvent(event)
        }

        Task { [weak self, sendspin] in
            await sendspin.setAudioEventHandler { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.audioEngine.handleAudioEvent(event)
                }
            }
        }
    }

    private func startObservers() {
        maObserverTask = Task { [weak self, musicAssistant] in
            let stream = await musicAssistant.snapshots()
            for await snap in stream {
                guard let self, !Task.isCancelled else { return }
                self.maSnapshot = snap
                self.recomputeNowPlaying()
            }
        }

        sendspinObserverTask = Task { [weak self, sendspin] in
            let stream = await sendspin.states()
            for await st in stream {
                guard let self, !Task.isCancelled else { return }
                self.sendspinState = st
                self.recomputeNowPlaying()
            }
        }
    }

    private func connectSavedServer() {
        guard settings.isSignedIn else { return }
        let settings = settings
        Task {
            await sendspin.setBluetoothOutputDelayMs(settings.bluetoothSyncDelayMs)
            await musicAssistant.start(serverURL: settings.serverURL, token: settings.authToken)
        }
        if settings.autoConnectSendspin { connectSendspin() }
        watchNetwork()
    }

    private func watchNetwork() {
        guard pathMonitor.pathUpdateHandler == nil else { return }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in self?.resumeConnections() }
        }
        pathMonitor.start(queue: .global(qos: .utility))
    }

    // MARK: - Connection & Settings

    var serverStatus: MaConnectionState { maSnapshot.connectionState }

    /// iOS closes the sockets of a suspended app, so check them whenever it comes back.
    func resumeConnections() {
        Task {
            await musicAssistant.resume()
            await sendspin.resume()
        }
        glasses.connectIfPossible()
    }

    func retryConnection() {
        guard settings.isSignedIn else { return }
        Task { await musicAssistant.start(serverURL: settings.serverURL, token: settings.authToken) }
    }

    func makeSignInSession(serverURL: String) -> SignInSession {
        SignInSession(serverURL: serverURL, wsFactory: URLSessionWebSocketFactory())
    }

    /// Name shown in Music Assistant's list of signed-in devices.
    static var deviceName: String { "GlassMA (\(UIDevice.current.name))" }

    /// Connects with a new token and saves it once the server has accepted it.
    func completeSignIn(serverURL: String, token: String) async throws {
        let url = MaURLHelper.normalizeHTTPURL(serverURL)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        try await musicAssistant.connect(serverURL: url, token: token)
        if url != settings.serverURL {
            settings.sendspinURL = ""
            settings.selectedPlayerId = nil
        }
        settings.serverURL = url
        settings.authToken = token
        settingsStore.save(settings)
        if settings.autoConnectSendspin { connectSendspin() }
        watchNetwork()
    }

    func signOut() {
        settings.authToken = ""
        settings.selectedPlayerId = nil
        settingsStore.save(settings)
        showsOnboarding = true
        Task {
            // Revokes the token on the server. Signing out still works when it's unreachable.
            if case .connected = maSnapshot.connectionState {
                _ = try? await musicAssistant.sendCommand("auth/logout")
            }
            await musicAssistant.disconnect()
            await sendspin.disconnect()
        }
    }

    func updateSettings(_ mutate: (inout GlassMASettings) -> Void) {
        let old = settings
        mutate(&settings)
        guard settings != old else { return }
        settingsStore.save(settings)
        if settings.bluetoothSyncDelayMs != old.bluetoothSyncDelayMs {
            let delay = settings.bluetoothSyncDelayMs
            Task { await sendspin.setBluetoothOutputDelayMs(delay) }
        }
        let identityChanged = settings.sendspinURL != old.sendspinURL || settings.playerName != old.playerName
        if settings.autoConnectSendspin != old.autoConnectSendspin || identityChanged {
            if settings.autoConnectSendspin { connectSendspin() } else { disconnectSendspin() }
        }
    }

    func connectSendspin() {
        guard settings.isSignedIn else { return }
        let endpoints = settings.sendspinURL.isEmpty
            ? SendspinEndpoint.automatic(serverURL: settings.serverURL, token: settings.authToken)
            : [SendspinEndpoint(url: settings.sendspinURL)]
        let (clientId, name) = (settings.sendspinClientId, settings.playerName)
        Task { await sendspin.start(endpoints: endpoints, clientId: clientId, playerName: name) }
    }

    func disconnectSendspin() {
        Task { await sendspin.disconnect(reason: "user_request") }
    }

    var glassesReadyForMusic: Bool { sendspinState.status == .connected }

    func isGlassesPlayer(_ player: MaPlayer) -> Bool {
        player.playerId == findGlassesMAPlayer()?.playerId
    }

    // MARK: - Player Selection & Multi-Room

    func findGlassesMAPlayer() -> MaPlayer? {
        let cid = settings.sendspinClientId
        let all = maSnapshot.players.values
        return all.first(where: { $0.playerId.caseInsensitiveCompare(cid) == .orderedSame })
            ?? all.first(where: { !cid.isEmpty && $0.playerId.localizedCaseInsensitiveContains(cid) })
            ?? all.first(where: {
                $0.name.caseInsensitiveCompare(settings.playerName) == .orderedSame
                    && $0.provider.localizedCaseInsensitiveContains("sendspin")
            })
    }

    func activePlayerId() -> String? {
        if let sel = settings.selectedPlayerId, maSnapshot.players[sel] != nil {
            return sel
        }
        return findGlassesMAPlayer()?.playerId
            ?? maSnapshot.players.values.first(where: \.isPlaying)?.playerId
            ?? maSnapshot.players.values.first(where: \.available)?.playerId
    }

    func selectPlayer(_ playerId: String) {
        settings.selectedPlayerId = playerId
        settingsStore.save(settings)
        recomputeNowPlaying()
    }

    func transferToGlasses() {
        guard let glasses = findGlassesMAPlayer() else {
            showToast("Your glasses aren't connected to the server yet")
            return
        }
        transferToPlayer(glasses.playerId)
    }

    func transferToPlayer(_ targetPlayerId: String) {
        guard let sourceId = activePlayerId(), sourceId != targetPlayerId else {
            selectPlayer(targetPlayerId)
            return
        }
        Task {
            do {
                try await musicAssistant.transferQueue(sourceQueueId: sourceId, targetQueueId: targetPlayerId)
                selectPlayer(targetPlayerId)
                let name = maSnapshot.players[targetPlayerId]?.name ?? targetPlayerId
                showToast("Moved playback to \(name)")
                speakIfEnabled("Moved music to \(name)")
            } catch {
                showToast("Couldn't move the music. \(ConnectionErrorText.describe(error))")
            }
        }
    }

    func toggleGroupWith(_ otherPlayerId: String) {
        guard let primaryId = activePlayerId(), primaryId != otherPlayerId,
              let other = maSnapshot.players[otherPlayerId]
        else { return }
        Task {
            do {
                if other.syncedTo == primaryId {
                    try await musicAssistant.ungroupPlayer(playerId: otherPlayerId)
                    showToast("Ungrouped \(other.name)")
                } else {
                    try await musicAssistant.groupPlayer(playerId: otherPlayerId, targetPlayerId: primaryId)
                    showToast("Grouped \(other.name)")
                }
            } catch {
                showToast("Couldn't change the group. \(ConnectionErrorText.describe(error))")
            }
        }
    }

    // MARK: - Playback Transport

    /// True while a dropped connection is being repaired too: commands wait briefly for it.
    private var isMAConnected: Bool {
        switch maSnapshot.connectionState {
        case .connected, .reconnecting: true
        default: false
        }
    }

    func togglePlayPause() {
        Task {
            if isMAConnected, let pid = activePlayerId() {
                do { try await musicAssistant.playPause(playerId: pid); return } catch {}
            }
            let playing = sendspinState.playbackState == "playing"
            await sendspin.sendControllerCommand(playing ? "pause" : "play")
        }
    }

    func play() {
        Task {
            if isMAConnected, let pid = activePlayerId() {
                do { try await musicAssistant.play(playerId: pid); return } catch {}
            }
            await sendspin.sendControllerCommand("play")
        }
    }

    func pause() {
        Task {
            if isMAConnected, let pid = activePlayerId() {
                do { try await musicAssistant.pause(playerId: pid); return } catch {}
            }
            await sendspin.sendControllerCommand("pause")
        }
    }

    func stop() {
        Task {
            if isMAConnected, let pid = activePlayerId() {
                do { try await musicAssistant.stop(playerId: pid); return } catch {}
            }
            await sendspin.sendControllerCommand("stop")
        }
    }

    func nextTrack() {
        Task {
            if isMAConnected, let pid = activePlayerId() {
                do { try await musicAssistant.nextTrack(playerId: pid); return } catch {}
            }
            await sendspin.sendControllerCommand("next")
        }
    }

    func previousTrack() {
        Task {
            if isMAConnected, let pid = activePlayerId() {
                do { try await musicAssistant.previousTrack(playerId: pid); return } catch {}
            }
            await sendspin.sendControllerCommand("previous")
        }
    }

    func setVolume(_ percent: Int) {
        let clamped = min(max(percent, 0), 100)
        Task {
            let pid = activePlayerId()
            if pid == nil || pid == findGlassesMAPlayer()?.playerId {
                await sendspin.setLocalVolume(clamped)
            }
            if isMAConnected, let pid {
                try? await musicAssistant.setVolume(playerId: pid, level: clamped)
            }
        }
    }

    func stepVolume(_ delta: Int) {
        let current = nowPlaying?.volume ?? sendspinState.volume
        setVolume(current + delta)
    }

    func setMute(_ muted: Bool) {
        Task {
            let pid = activePlayerId()
            if pid == nil || pid == findGlassesMAPlayer()?.playerId {
                await sendspin.setLocalVolume(sendspinState.volume, muted: muted)
            }
            if isMAConnected, let pid {
                try? await musicAssistant.setMute(playerId: pid, muted: muted)
            }
        }
    }

    func seek(to seconds: Int) {
        Task {
            guard isMAConnected, let pid = activePlayerId() else { return }
            try? await musicAssistant.seek(playerId: pid, positionSeconds: seconds)
        }
    }

    func toggleShuffle() {
        guard let np = nowPlaying else { return }
        let next = !np.shuffleEnabled
        Task {
            if isMAConnected {
                try? await musicAssistant.setShuffle(queueId: np.queueId, enabled: next)
            } else {
                await sendspin.sendControllerCommand(next ? "shuffle" : "unshuffle")
            }
        }
    }

    func cycleRepeat() {
        guard let np = nowPlaying else { return }
        let next: String = switch np.repeatMode.lowercased() {
        case "off": "all"
        case "all": "one"
        default: "off"
        }
        Task {
            if isMAConnected {
                try? await musicAssistant.setRepeat(queueId: np.queueId, mode: next)
            } else {
                await sendspin.sendControllerCommand("repeat_\(next)")
            }
        }
    }

    // MARK: - Library & Search

    func searchLibrary(_ query: String) {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchResults = nil
            return
        }
        Task {
            searchLoading = true
            do {
                searchResults = try await musicAssistant.search(query: query)
            } catch {
                showToast("Couldn't search. \(ConnectionErrorText.describe(error))")
            }
            searchLoading = false
        }
    }

    func loadLibrary(category: MaLibraryCategory) {
        Task {
            libraryLoading = true
            do {
                libraryItems = try await musicAssistant.libraryItems(category: category)
            } catch {
                showToast("Couldn't load your library. \(ConnectionErrorText.describe(error))")
            }
            libraryLoading = false
        }
    }

    func playMediaItem(_ item: MaMediaItem, radioMode: Bool = false) {
        guard let pid = activePlayerId() else {
            showToast("Choose a player first")
            return
        }
        Task {
            do {
                try await musicAssistant.playMedia(queueId: pid, mediaURI: item.uri, radioMode: radioMode)
                showToast("Playing \(item.name)")
            } catch {
                showToast("Couldn't play that. \(ConnectionErrorText.describe(error))")
            }
        }
    }

    func resolveImageURL(_ image: MaImage?, size: Int = 256) -> String? {
        MaURLHelper.resolveImageURL(
            image: image,
            serverBaseURL: settings.serverURL,
            schemaVersion: maSnapshot.serverInfo?.schemaVersion ?? 0,
            size: size
        )
    }

    // MARK: - Glasses Actions & Voice Commands

    func triggerGlassesVoiceListening() {
        if glasses.isListeningForSpeech {
            glasses.stopVoiceListening()
            return
        }
        guard glasses.isActive else {
            showsGlassesSetup = true
            return
        }
        Task {
            if !glasses.microphonePermissionGranted {
                let granted = await glasses.requestMicrophonePermission()
                guard granted else { return }
            }
            glasses.startVoiceListening()
        }
    }

    func executeVoiceTranscript(_ transcript: String) {
        let cmd = VoiceCommandParser.parse(transcript)
        Task {
            switch cmd {
            case .play:
                play(); announce("Resuming playback")
            case .pause:
                pause(); announce("Paused")
            case .stop:
                stop(); announce("Stopped")
            case .nextTrack:
                nextTrack(); announce("Skipping track")
            case .previousTrack:
                previousTrack(); announce("Previous track")
            case .volumeUp:
                stepVolume(10); announce("Volume up")
            case .volumeDown:
                stepVolume(-10); announce("Volume down")
            case .setVolume(let pct):
                setVolume(pct); announce("Volume \(pct) percent")
            case .mute:
                setMute(true); lastVoiceStatus = "Muted"
            case .unmute:
                setMute(false); announce("Unmuted")
            case .setShuffle(let enabled):
                if let np = nowPlaying, isMAConnected {
                    try? await musicAssistant.setShuffle(queueId: np.queueId, enabled: enabled)
                } else {
                    await sendspin.sendControllerCommand(enabled ? "shuffle" : "unshuffle")
                }
                announce(enabled ? "Shuffle on" : "Shuffle off")
            case .setRepeat(let mode):
                if let np = nowPlaying, isMAConnected {
                    try? await musicAssistant.setRepeat(queueId: np.queueId, mode: mode)
                } else {
                    await sendspin.sendControllerCommand("repeat_\(mode)")
                }
                announce("Repeat \(mode)")
            case .whatsPlaying:
                if let np = nowPlaying, !np.title.isEmpty, np.title != "Nothing Playing" {
                    let artistPart = np.artist.isEmpty ? "" : " by \(np.artist)"
                    announce("Now playing \(np.title)\(artistPart) on \(np.playerName)")
                } else {
                    announce("Nothing is playing right now")
                }
            case .transferTo(let room):
                if let target = matchPlayer(named: room) {
                    transferToPlayer(target.playerId)
                } else {
                    announce("I couldn't find a player named \(room)")
                }
            case .groupWith(let room):
                if let target = matchPlayer(named: room), let primary = activePlayerId() {
                    do {
                        try await musicAssistant.groupPlayer(playerId: target.playerId, targetPlayerId: primary)
                        announce("Grouped with \(target.name)")
                    } catch {
                        announce("Could not group with \(target.name)")
                    }
                } else {
                    announce("I couldn't find a player named \(room)")
                }
            case .ungroup:
                if let pid = activePlayerId() {
                    try? await musicAssistant.ungroupPlayer(playerId: pid)
                    announce("Ungrouped")
                }
            case .playQuery(let query, let targetRoom, let radioMode):
                await handleVoicePlayQuery(query: query, targetRoom: targetRoom, radioMode: radioMode)
            case .unknown(let raw):
                announce("Didn't catch that: \(raw)")
            }
        }
    }

    private func handleVoicePlayQuery(query: String, targetRoom: String?, radioMode: Bool) async {
        guard isMAConnected else {
            announce("Sign in to Music Assistant first to search your library")
            return
        }
        let targetPlayer = targetRoom.flatMap(matchPlayer(named:))
            ?? activePlayerId().flatMap { maSnapshot.players[$0] }
        guard let targetId = targetPlayer?.playerId ?? activePlayerId() else {
            announce("No Music Assistant player available")
            return
        }

        lastVoiceStatus = "Searching for \"\(query)\"…"
        do {
            let results = try await musicAssistant.search(query: query, limit: 5)
            guard let best = results.bestMatch() else {
                announce("No results found for \(query)")
                return
            }
            try await musicAssistant.playMedia(queueId: targetId, mediaURI: best.uri, radioMode: radioMode)
            let roomSuffix = (targetRoom != nil && targetPlayer != nil) ? " on \(targetPlayer!.name)" : ""
            let artistPart = (!best.artistDisplay.isEmpty && best.artistDisplay != best.mediaType)
                ? " by \(best.artistDisplay)"
                : ""
            let radioSuffix = radioMode ? " radio" : ""
            announce("Playing \(best.name)\(artistPart)\(radioSuffix)\(roomSuffix)")
        } catch {
            announce("Couldn't play \(query)")
        }
    }

    private func matchPlayer(named spoken: String) -> MaPlayer? {
        let needle = spoken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if needle.contains("glass") || needle.contains("ray-ban") || needle.contains("rayban") {
            if let g = findGlassesMAPlayer() { return g }
        }
        let all = maSnapshot.players.values
        return all.first(where: { $0.name.lowercased() == needle })
            ?? all.first(where: { $0.name.lowercased().contains(needle) })
            ?? all.first(where: { $0.name.count >= 3 && needle.contains($0.name.lowercased()) })
    }

    private func handleGlassesEvent(_ event: GlassesEvent) {
        switch event {
        case .tap: togglePlayPause()
        case .swipe(.forward), .captureDoublePress: nextTrack()
        case .swipe(.back): previousTrack()
        case .swipe(.up): stepVolume(5)
        case .swipe(.down): stepVolume(-5)
        case .slide(let direction): stepVolume(direction == .forward ? 3 : -3)
        case .back: stop()
        case .capturePress: triggerGlassesVoiceListening()
        case .transcript(let text, let isFinal):
            if isFinal { executeVoiceTranscript(text) }
        case .launchedByVoice:
            connectSendspin()
            glasses.startSession()
            announce("GlassMA is ready")
        }
    }

    private func announce(_ text: String) {
        lastVoiceStatus = text
        showToast(text)
        speakIfEnabled(text)
    }

    private func speakIfEnabled(_ text: String) {
        if settings.voiceFeedbackEnabled {
            audioEngine.speakFeedback(text)
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
    }

    private func recomputeNowPlaying() {
        let players = maSnapshot.players
        let queues = maSnapshot.queues
        let selected = activePlayerId().flatMap { players[$0] }

        let computed: MaNowPlaying?
        if let selected {
            let queue = queues[selected.activeSource ?? selected.playerId] ?? queues[selected.playerId]
            let item = queue?.currentItem
            let media = item?.mediaItem
            let playerMedia = selected.currentMedia

            let title = media?.name ?? playerMedia?.title ?? item?.name ?? sendspinState.metadata.title ?? "Nothing Playing"
            let artist = media?.artistDisplay ?? playerMedia?.artist ?? sendspinState.metadata.artist ?? ""
            let album = media?.album?.name ?? playerMedia?.album ?? sendspinState.metadata.album ?? ""
            let artwork = resolveImageURL(item?.image ?? media?.primaryImage, size: 512)
                ?? playerMedia?.imageUrl
                ?? sendspinState.metadata.artworkUrl

            computed = MaNowPlaying(
                playerId: selected.playerId,
                playerName: selected.name,
                title: title,
                artist: artist,
                album: album,
                artworkUrl: artwork,
                isPlaying: selected.isPlaying,
                volume: selected.volumeLevel ?? sendspinState.volume,
                muted: selected.volumeMuted ?? sendspinState.muted,
                elapsedSeconds: queue?.elapsedTime ?? selected.elapsedTime ?? 0,
                durationSeconds: media?.duration ?? item?.duration ?? playerMedia?.duration ?? 0,
                shuffleEnabled: queue?.shuffleEnabled ?? sendspinState.shuffle,
                repeatMode: queue?.repeatMode ?? sendspinState.repeatMode,
                queueId: queue?.queueId ?? selected.playerId
            )
        } else if sendspinState.status == .connected {
            computed = MaNowPlaying(
                playerId: sendspinState.clientId,
                playerName: sendspinState.playerName,
                title: sendspinState.metadata.title ?? "Nothing Playing",
                artist: sendspinState.metadata.artist ?? "",
                album: sendspinState.metadata.album ?? "",
                artworkUrl: sendspinState.metadata.artworkUrl,
                isPlaying: sendspinState.playbackState == "playing" || sendspinState.isStreamingAudio,
                volume: sendspinState.volume,
                muted: sendspinState.muted,
                elapsedSeconds: Double(sendspinState.metadata.trackProgressMs ?? 0) / 1000.0,
                durationSeconds: Int((sendspinState.metadata.trackDurationMs ?? 0) / 1000),
                shuffleEnabled: sendspinState.shuffle,
                repeatMode: sendspinState.repeatMode,
                queueId: sendspinState.clientId
            )
        } else {
            computed = nil
        }

        if computed?.elapsedSeconds != nowPlaying?.elapsedSeconds
            || computed?.title != nowPlaying?.title
            || computed?.isPlaying != nowPlaying?.isPlaying
        {
            elapsedMeasuredAt = Date()
        }
        nowPlaying = computed
        audioEngine.updateNowPlayingInfo(computed)

        if let title = computed?.title, !title.isEmpty, title != "Nothing Playing", title != lastAnnouncedTitle {
            let prev = lastAnnouncedTitle
            lastAnnouncedTitle = title
            if prev != nil && settings.announceTrackChanges && computed?.isPlaying == true {
                let artistPart = (computed?.artist.isEmpty == false) ? " by \(computed!.artist)" : ""
                speakIfEnabled("\(title)\(artistPart)")
            }
        }
    }
}
