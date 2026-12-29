import GlassMACore
import SwiftUI

enum GlassMATab: String, Hashable {
    case listen, library, players, settings
}

struct MainTabView: View {
    @Bindable var coordinator: GlassMACoordinator
    @State private var selectedTab: GlassMATab = .listen
    @State private var showsSignIn = false

    var body: some View {
        TabView(selection: $selectedTab) {
            tab(.listen, "Listen", "headphones") {
                NowPlayingView(coordinator: coordinator)
            }
            tab(.library, "Library", "music.note.list") {
                LibraryView(coordinator: coordinator)
                    .safeAreaInset(edge: .bottom) { miniPlayer }
            }
            tab(.players, "Players", "hifispeaker.2.fill") {
                PlayersView(coordinator: coordinator)
                    .safeAreaInset(edge: .bottom) { miniPlayer }
            }
            tab(.settings, "Settings", "gearshape.fill") {
                SettingsView(coordinator: coordinator)
            }
        }
        .sheet(isPresented: $showsSignIn) {
            SignInSheet(coordinator: coordinator)
        }
        .sheet(isPresented: $coordinator.showsGlassesSetup) {
            GlassesSetupSheet(glasses: coordinator.glasses)
        }
    }

    private func tab(
        _ tab: GlassMATab, _ title: String, _ symbol: String, @ViewBuilder content: () -> some View
    ) -> some View {
        NavigationStack {
            content().safeAreaInset(edge: .top) { connectionBanner }
        }
        .tabItem { Label(title, systemImage: symbol) }
        .tag(tab)
    }

    /// Only appears when the server isn't available, with the one thing the user can do about it.
    @ViewBuilder
    private var connectionBanner: some View {
        let status = coordinator.serverStatus
        if !status.isConnected {
            HStack(spacing: 10) {
                if status.needsSignIn {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                } else if case .error = status {
                    Image(systemName: "wifi.exclamationmark")
                } else {
                    ProgressView().controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(status.needsSignIn ? "Signed out" : status.shortLabel)
                        .font(.subheadline.weight(.semibold))
                    if let problem = status.problem {
                        Text(problem).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if status.needsSignIn {
                    Button("Sign In") { showsSignIn = true }
                } else {
                    Button("Retry") { coordinator.retryConnection() }
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    @ViewBuilder
    private var miniPlayer: some View {
        if let np = coordinator.nowPlaying, np.title != "Nothing Playing" {
            HStack(spacing: 12) {
                Button { selectedTab = .listen } label: {
                    HStack(spacing: 12) {
                        Artwork(url: np.artworkUrl, cornerRadius: 6).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(np.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(np.playerName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the player")

                Button { coordinator.togglePlayPause() } label: {
                    Image(systemName: np.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(np.isPlaying ? "Pause" : "Play")
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }
}
