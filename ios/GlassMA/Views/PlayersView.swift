import GlassMACore
import SwiftUI

struct PlayersView: View {
    @Bindable var coordinator: GlassMACoordinator

    private var players: [MaPlayer] {
        coordinator.maSnapshot.players.values
            .filter { $0.enabled && $0.available }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let glasses = coordinator.findGlassesMAPlayer()
        List {
            Section("Glasses") {
                if let glasses, glasses.available {
                    row(glasses)
                } else {
                    offlineGlasses
                }
            }
            let speakers = players.filter { $0.playerId != glasses?.playerId }
            if !speakers.isEmpty {
                Section("Speakers") {
                    ForEach(speakers) { row($0) }
                }
            }
        }
        .navigationTitle("Players")
    }

    private var offlineGlasses: some View {
        HStack(spacing: 14) {
            icon("eyeglasses", selected: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(coordinator.settings.playerName)
                Text(offlineLabel).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if coordinator.sendspinState.status == .connecting {
                ProgressView()
            } else if coordinator.sendspinState.status != .connected {
                Button("Connect") { coordinator.connectSendspin() }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
    }

    private var offlineLabel: String {
        switch coordinator.sendspinState.status {
        case .connected, .connecting: coordinator.sendspinState.errorMessage ?? "Connecting…"
        case .error, .disconnected: coordinator.sendspinState.errorMessage ?? "Not connected"
        }
    }

    private func row(_ player: MaPlayer) -> some View {
        let activeId = coordinator.activePlayerId()
        let selected = player.playerId == activeId
        let grouped = activeId != nil && player.syncedTo == activeId
        return HStack(spacing: 14) {
            Button { coordinator.selectPlayer(player.playerId) } label: {
                HStack(spacing: 14) {
                    icon(coordinator.isGlassesPlayer(player) ? "eyeglasses" : "hifispeaker.fill", selected: selected)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.name).lineLimit(1)
                        Text(subtitle(player, grouped: grouped))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if !selected {
                Menu {
                    Button("Move Music Here", systemImage: "arrow.right.circle") {
                        coordinator.transferToPlayer(player.playerId)
                    }
                    if activeId != nil {
                        Button(grouped ? "Remove from Group" : "Play Together",
                               systemImage: grouped ? "minus.circle" : "plus.circle") {
                            coordinator.toggleGroupWith(player.playerId)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 44)
                }
                .accessibilityLabel("More for \(player.name)")
            }
        }
    }

    private func subtitle(_ player: MaPlayer, grouped: Bool) -> String {
        if grouped { return "Playing together" }
        if player.isPlaying { return player.currentMedia?.title ?? "Playing" }
        return player.isPaused ? "Paused" : "Idle"
    }

    private func icon(_ symbol: String, selected: Bool) -> some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(selected ? Color.accentColor : .secondary)
            .frame(width: 32)
            .accessibilityHidden(true)
    }
}
