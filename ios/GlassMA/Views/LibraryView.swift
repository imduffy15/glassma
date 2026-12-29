import GlassMACore
import SwiftUI

struct LibraryView: View {
    @Bindable var coordinator: GlassMACoordinator

    @State private var query = ""
    @State private var category: MaLibraryCategory = .playlists

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var items: [MaMediaItem] {
        isSearching ? coordinator.searchResults?.allItems() ?? [] : coordinator.libraryItems
    }
    private var isLoading: Bool { isSearching ? coordinator.searchLoading : coordinator.libraryLoading }

    var body: some View {
        List(items) { item in
            row(item).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView()
            } else if items.isEmpty && coordinator.serverStatus.isConnected {
                if isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    ContentUnavailableView("No \(category.rawValue.lowercased())", systemImage: "music.note.list")
                }
            }
        }
        .safeAreaInset(edge: .top) { if !isSearching { categories } }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { coordinator.searchLibrary(query) }
        }
        .task(id: LoadKey(category: category, connected: coordinator.serverStatus.isConnected)) {
            if coordinator.serverStatus.isConnected { coordinator.loadLibrary(category: category) }
        }
    }

    /// Loads again after a reconnect as well as when the category changes.
    private struct LoadKey: Equatable {
        let category: MaLibraryCategory
        let connected: Bool
    }

    private var categories: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(MaLibraryCategory.allCases) { option in
                    let selected = option == category
                    Button(option.rawValue) { category = option }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(selected ? Color.primary : Color(.secondarySystemFill), in: Capsule())
                        .foregroundStyle(selected ? Color(.systemBackground) : .primary)
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .background(.bar)
    }

    private func row(_ item: MaMediaItem) -> some View {
        HStack(spacing: 12) {
            Button { coordinator.playMediaItem(item) } label: {
                HStack(spacing: 12) {
                    Artwork(url: coordinator.resolveImageURL(item.primaryImage, size: 160))
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).lineLimit(1)
                        if let subtitle = subtitle(for: item) {
                            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Plays")

            Menu {
                Button("Play", systemImage: "play.fill") { coordinator.playMediaItem(item) }
                Button("Start Radio", systemImage: "dot.radiowaves.left.and.right") {
                    coordinator.playMediaItem(item, radioMode: true)
                }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 44)
            }
            .accessibilityLabel("More for \(item.name)")
        }
    }

    /// The artist, plus the kind of item in mixed search results.
    private func subtitle(for item: MaMediaItem) -> String? {
        let artist = item.artistDisplay == item.mediaType ? nil : item.artistDisplay
        let kind = isSearching ? item.mediaType.capitalized : nil
        let parts = [kind, artist].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
