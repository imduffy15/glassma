import AVFoundation
import Foundation
import GlassMACore
import MediaPlayer
import OSLog

struct AudioOutputStatus: Equatable, Sendable {
    var activeRouteName: String = "iPhone Speaker"
    var isBluetoothA2DP: Bool = false
    var isRayBanAudioActive: Bool = false
}

/// Synchronized Sendspin PCM audio renderer + iOS AVAudioSession Bluetooth A2DP router
/// + Lock Screen / Bluetooth AVRCP MediaPlayer remote controls + TTS ear-level feedback.
@MainActor
final class SendspinAudioEngine {
    private static let logger = Logger(subsystem: "ie.ianduffy.glassma", category: "Audio")

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let synthesizer = AVSpeechSynthesizer()
    private let clockSync: ClockSync

    private var currentFormat = SendspinStreamFormat()
    private var avFormat: AVAudioFormat?
    private var isEngineConfigured = false
    private var volumePercent: Int = 80
    private var isMuted: Bool = false
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?

    var onRouteChanged: ((AudioOutputStatus, Bool) -> Void)?
    var onRemoteCommand: ((RemoteMediaAction) -> Void)?

    enum RemoteMediaAction {
        case play
        case pause
        case togglePlayPause
        case nextTrack
        case previousTrack
        case seek(TimeInterval)
    }

    init(clockSync: ClockSync) {
        self.clockSync = clockSync
        setupAudioSession(activate: false)
        setupRemoteCommandCenter()
        observeAudioRoutes()
    }

    func handleAudioEvent(_ event: SendspinAudioEvent) {
        switch event {
        case .streamStarted(let format):
            startStream(format: format)
        case .audioFrame(let frame):
            scheduleFrame(frame)
        case .clearBuffer:
            clearBuffers()
        case .streamEnded:
            stopStream()
        case .volumeChanged(let volume, let muted):
            volumePercent = volume
            isMuted = muted
            applyGain()
        case .outputDelayChanged:
            break
        }
    }

    func currentOutputStatus() -> AudioOutputStatus {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let bt = outputs.first(where: {
            $0.portType == .bluetoothA2DP || $0.portType == .bluetoothLE || $0.portType == .bluetoothHFP
        }) {
            let name = bt.portName
            let isRayBan = name.localizedCaseInsensitiveContains("ray-ban")
                || name.localizedCaseInsensitiveContains("rayban")
                || name.localizedCaseInsensitiveContains("meta")
            return AudioOutputStatus(activeRouteName: name, isBluetoothA2DP: true, isRayBanAudioActive: isRayBan)
        }
        let first = outputs.first?.portName ?? "iPhone Speaker"
        return AudioOutputStatus(activeRouteName: first, isBluetoothA2DP: false, isRayBanAudioActive: false)
    }

    func speakFeedback(_ text: String) {
        guard !text.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        utterance.volume = 0.9
        synthesizer.speak(utterance)
    }

    func updateNowPlayingInfo(_ nowPlaying: MaNowPlaying?) {
        guard let np = nowPlaying else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: np.title,
            MPMediaItemPropertyArtist: np.artist,
            MPMediaItemPropertyAlbumTitle: np.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: np.elapsedSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: np.isPlaying ? 1.0 : 0.0,
        ]
        if np.durationSeconds > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = Double(np.durationSeconds)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = np.isPlaying ? .playing : .paused
    }

    private func setupAudioSession(activate: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.allowBluetoothA2DP, .allowAirPlay]
            )
            // Only take over audio when there is something to play, so launching GlassMA
            // doesn't stop another app's music.
            if activate { try session.setActive(true) }
        } catch {
            Self.logger.error("AVAudioSession setup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func startStream(format: SendspinStreamFormat) {
        currentFormat = format
        setupAudioSession(activate: true)

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(format.sampleRate),
            channels: AVAudioChannelCount(max(1, format.channels)),
            interleaved: false
        ) else { return }

        if !isEngineConfigured || avFormat != targetFormat {
            if engine.isRunning {
                playerNode.stop()
                engine.stop()
            }
            if !isEngineConfigured {
                engine.attach(playerNode)
                isEngineConfigured = true
            } else {
                engine.disconnectNodeOutput(playerNode)
            }
            engine.connect(playerNode, to: engine.mainMixerNode, format: targetFormat)
            avFormat = targetFormat
        }

        applyGain()
        do {
            if !engine.isRunning {
                try engine.start()
            }
            if !playerNode.isPlaying {
                playerNode.play()
            }
        } catch {
            Self.logger.error("AVAudioEngine start failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func scheduleFrame(_ frame: SendspinAudioFrame) {
        guard let avFormat, engine.isRunning else { return }

        // Drop severely stale chunks (> 200ms late) when synchronized
        if clockSync.isSynchronized {
            let playTimeUs = clockSync.serverToClientPlayTimeUs(frame.serverTimestampUs)
            let leadUs = playTimeUs - clockSync.nowUs()
            if leadUs < -200_000 {
                return
            }
        }

        let channels = Int(avFormat.channelCount)
        let decoded = SendspinBinaryParser.decodePCMToFloatChannels(
            frame.audioBytes,
            channels: channels,
            bitDepth: currentFormat.bitDepth
        )
        guard let firstChannel = decoded.first, !firstChannel.isEmpty else { return }
        let frameCount = AVAudioFrameCount(firstChannel.count)

        guard let buffer = AVAudioPCMBuffer(pcmFormat: avFormat, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount

        if let channelData = buffer.floatChannelData {
            for ch in 0..<min(channels, decoded.count) {
                decoded[ch].withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress else { return }
                    channelData[ch].update(from: base, count: Int(frameCount))
                }
            }
        }

        if !playerNode.isPlaying {
            playerNode.play()
        }
        playerNode.scheduleBuffer(buffer)
    }

    private func clearBuffers() {
        playerNode.stop()
        if engine.isRunning {
            playerNode.play()
        }
    }

    private func stopStream() {
        playerNode.stop()
    }

    private func applyGain() {
        let normalized = Float(min(max(volumePercent, 0), 100)) / 100.0
        playerNode.volume = isMuted ? 0.0 : (normalized * normalized)
    }

    private func setupRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemoteCommand?(.play) }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemoteCommand?(.pause) }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemoteCommand?(.togglePlayPause) }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemoteCommand?(.nextTrack) }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onRemoteCommand?(.previousTrack) }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.onRemoteCommand?(.seek(posEvent.positionTime)) }
            return .success
        }
    }

    private func observeAudioRoutes() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let reasonRaw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = reasonRaw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            let deviceDisconnected = reason == .oldDeviceUnavailable
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onRouteChanged?(self.currentOutputStatus(), deviceDisconnected)
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor [weak self] in
                if type == .began {
                    self?.onRemoteCommand?(.pause)
                }
            }
        }
    }
}
