import GlassMACore
import SwiftUI

struct PlayersView: View {
    @Bindable var coordinator: GlassMACoordinator

    private var sortedPlayers: [MaPlayer] {
        coordinator.maSnapshot.players.values
            .filter(\.enabled)
            .sorted { a, b in
                let aIsGlasses = a.playerId.caseInsensitiveCompare(coordinator.settings.sendspinClientId) == .orderedSame
                let bIsGlasses = b.playerId.caseInsensitiveCompare(coordinator.settings.sendspinClientId) == .orderedSame
                if aIsGlasses != bIsGlasses { return aIsGlasses }
                if a.available != b.available { return a.available }
                if a.isPlaying != b.isPlaying { return a.isPlaying }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    var body: some View {
        List {
            Section("Ray-Ban Meta Gen 2 Audio Sink") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "eyeglasses").foregroundStyle(.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(coordinator.sendspinState.playerName).font(.headline)
                            Text(sendspinSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if coordinator.sendspinState.isStreamingAudio, let fmt = coordinator.sendspinState.streamFormat {
                        Text("Streaming \(fmt.codec.uppercased()) \(fmt.sampleRate / 1000)kHz \(fmt.bitDepth)-bit \(fmt.channels)ch -> Bluetooth A2DP")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    HStack {
                        if coordinator.sendspinState.status == .connected {
                            Button("Disconnect") { coordinator.disconnectSendspin() }
                                .buttonStyle(.bordered)
                            Button("Move Music Here") { coordinator.transferToGlasses() }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button("Connect Ray-Ban Glasses via Sendspin") { coordinator.connectSendspin() }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Music Assistant Players (\(sortedPlayers.count))") {
                if sortedPlayers.isEmpty {
                    Text("Sign in to Music Assistant in Setup to manage all rooms and multi-room sync groups.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    let activeId = coordinator.activePlayerId()
                    ForEach(sortedPlayers) { player in
                        let isSelected = player.playerId == activeId
                        let isGrouped = activeId != nil && player.syncedTo == activeId

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: player.playerId.caseInsensitiveCompare(coordinator.settings.sendspinClientId) == .orderedSame ? "eyeglasses" : "hifispeaker.fill")
                                    .foregroundStyle(isSelected ? Color.cyan : (player.isPlaying ? Color.green : Color.secondary))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(player.name).font(.subheadline.weight(.semibold))
                                    Text(player.currentMedia?.title ?? "\(player.effectiveState.capitalized) · \(player.provider)")
                                        .font(.caption)
                                        .foregroundStyle(player.isPlaying ? Color.green : Color.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.cyan)
                                }
                            }

                            if !isSelected {
                                HStack(spacing: 8) {
                                    Button("Control") { coordinator.selectPlayer(player.playerId) }
                                        .buttonStyle(.bordered)
                                    Button("Transfer") { coordinator.transferToPlayer(player.playerId) }
                                        .buttonStyle(.bordered)
                                    if activeId != nil && player.available {
                                        Button(isGrouped ? "Ungroup" : "Group") {
                                            coordinator.toggleGroupWith(player.playerId)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(.purple)
                                    }
                                }
                                .font(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Players")
    }

    private var sendspinSubtitle: String {
        switch coordinator.sendspinState.status {
        case .connected:
            let server = coordinator.sendspinState.serverName ?? "Music Assistant"
            if coordinator.sendspinState.clockSynced {
                return String(format: "Connected to %@ · RTT %.1f ms", server, coordinator.sendspinState.rttMs)
            }
            return "Connected to \(server)"
        case .connecting:
            return "Connecting to Sendspin…"
        case .error:
            return coordinator.sendspinState.errorMessage ?? "Connection error"
        case .disconnected:
            return "Tap Connect so your Ray-Ban glasses appear in Music Assistant"
        }
    }
}
