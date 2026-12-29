import GlassMACore
import MWDATCore
import SwiftUI

enum GlassMATab: Hashable {
    case playing
    case library
    case players
    case setup
}

struct MainTabView: View {
    @Bindable var coordinator: GlassMACoordinator
    @State private var selectedTab: GlassMATab = .playing

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                NowPlayingView(
                    coordinator: coordinator,
                    onOpenSetup: { selectedTab = .setup },
                    onOpenPlayers: { selectedTab = .players }
                )
                .toolbar { statusToolbar }
            }
            .tabItem { Label("Playing", systemImage: "play.circle.fill") }
            .tag(GlassMATab.playing)

            NavigationStack {
                LibraryView(
                    coordinator: coordinator,
                    onOpenSetup: { selectedTab = .setup }
                )
                .toolbar { statusToolbar }
            }
            .tabItem { Label("Library", systemImage: "music.note.list") }
            .tag(GlassMATab.library)

            NavigationStack {
                PlayersView(coordinator: coordinator)
                    .toolbar { statusToolbar }
            }
            .tabItem { Label("Players", systemImage: "hifispeaker.2.fill") }
            .tag(GlassMATab.players)

            NavigationStack {
                SetupView(coordinator: coordinator)
                    .toolbar { statusToolbar }
            }
            .tabItem { Label("Setup", systemImage: "gearshape.fill") }
            .tag(GlassMATab.setup)
        }
        .tint(Color.cyan)
        .overlay(alignment: .top) {
            if let toast = coordinator.toastMessage {
                ToastBanner(message: toast) {
                    coordinator.toastMessage = nil
                }
                .padding(.top, 56)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: toast) {
                    try? await Task.sleep(for: .seconds(3))
                    if coordinator.toastMessage == toast {
                        coordinator.toastMessage = nil
                    }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var statusToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 6) {
                StatusPill(label: "Glasses", color: glassesColor)
                StatusPill(label: "Audio", color: sendspinColor)
                StatusPill(label: "MA", color: maColor)
            }
        }
    }

    private var glassesColor: Color {
        if coordinator.wearables.sessionState == .started { return .green }
        if coordinator.audioStatus.isRayBanAudioActive || coordinator.audioStatus.isBluetoothA2DP { return .orange }
        return .secondary
    }

    private var sendspinColor: Color {
        switch coordinator.sendspinState.status {
        case .connected: .green
        case .connecting: .orange
        case .error: .red
        case .disconnected: .secondary
        }
    }

    private var maColor: Color {
        switch coordinator.maSnapshot.connectionState {
        case .connected: .green
        case .connecting, .authenticating: .orange
        case .error: .red
        case .disconnected: .secondary
        }
    }
}

private struct StatusPill: View {
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct ToastBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform")
                .foregroundStyle(.cyan)
            Text(message)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: Capsule())
        .onTapGesture(perform: onDismiss)
    }
}
