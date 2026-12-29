import GlassMACore
import SwiftUI

struct LibraryView: View {
    @Bindable var coordinator: GlassMACoordinator
    let onOpenSetup: () -> Void

    @State private var query: String = ""
    @State private var selectedCategory: MaLibraryCategory = .playlists

    private var isConnected: Bool {
        if case .connected = coordinator.maSnapshot.connectionState { return true }
        return false
    }

    var body: some View {
        Group {
            if !isConnected {
                ContentUnavailableView {
                    Label("Music Assistant Not Connected", systemImage: "music.note.house")
                } description: {
                    Text("Sign in to your Music Assistant server in Setup to search and browse your library.")
                } actions: {
                    Button("Open Setup", action: onOpenSetup)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 10) {
                    if query.isEmpty {
                        Picker("Category", selection: $selectedCategory) {
                            ForEach(MaLibraryCategory.allCases) { cat in
                                Text(cat.rawValue).tag(cat)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                    }

                    let items = (!query.isEmpty ? coordinator.searchResults?.allItems() : nil) ?? coordinator.libraryItems
                    let loading = !query.isEmpty ? coordinator.searchLoading : coordinator.libraryLoading

                    if loading {
                        ProgressView().padding(.top, 40)
                        Spacer()
                    } else if items.isEmpty {
                        ContentUnavailableView(
                            query.isEmpty ? "No \(selectedCategory.rawValue)" : "No Results",
                            systemImage: "magnifyingglass"
                        )
                    } else {
                        List(items) { item in
                            HStack(spacing: 12) {
                                Group {
                                    if let art = coordinator.resolveImageURL(item.primaryImage, size: 120),
                                       let url = URL(string: art)
                                    {
                                        AsyncImage(url: url) { img in
                                            img.resizable().scaledToFill()
                                        } placeholder: {
                                            Color.secondary.opacity(0.2)
                                        }
                                    } else {
                                        Image(systemName: "music.note")
                                            .foregroundStyle(.cyan)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .background(Color.secondary.opacity(0.15))
                                    }
                                }
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 8))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(item.mediaType.capitalized) · \(item.artistDisplay)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    coordinator.playMediaItem(item, radioMode: true)
                                } label: {
                                    Image(systemName: "dot.radiowaves.left.and.right")
                                        .foregroundStyle(.purple)
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    coordinator.playMediaItem(item, radioMode: false)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .foregroundStyle(.cyan)
                                }
                                .buttonStyle(.borderless)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                coordinator.playMediaItem(item, radioMode: false)
                            }
                        }
                        .listStyle(.plain)
                    }
                }
                .searchable(text: $query, prompt: "Search tracks, artists, albums, playlists…")
                .onSubmit(of: .search) {
                    coordinator.searchLibrary(query)
                }
                .onChange(of: query) { _, newValue in
                    if newValue.isEmpty { coordinator.searchLibrary("") }
                }
                .task(id: selectedCategory) {
                    if query.isEmpty { coordinator.loadLibrary(category: selectedCategory) }
                }
            }
        }
        .navigationTitle("Library")
    }
}
