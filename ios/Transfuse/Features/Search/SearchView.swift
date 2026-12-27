import SwiftUI

/// Search across live channels, the Jellyfin library and books on this device.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var scope: Scope = .everything
    @State private var found: [JellyfinItem] = []
    @State private var searching = false
    @AppStorage("recentSearches") private var recent = ""

    enum Scope: String, CaseIterable, Identifiable {
        case everything = "All", video = "Films & Shows", songs = "Songs", albums = "Albums"
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    if !recent.isEmpty {
                        Section {
                            ForEach(recent.components(separatedBy: "\n"), id: \.self) { term in
                                Button(term) { query = term }
                                    .font(.zBody)
                                    .foregroundStyle(Palette.textPrimary)
                            }
                            Button("Clear", role: .destructive) { recent = "" }.font(.zBody)
                        } header: {
                            Eyebrow(text: "Recent")
                        }
                    }
                } else {
                    matches
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Films, channels, music, books")
            .onSubmit(of: .search) { remember(query) }
            .searchScopes($scope) {
                ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
            }
            .navigationDestination(for: JellyfinItem.self) { JellyfinItemDestination(item: $0) }
            .task(id: query) {
                guard model.jellyfin.isConnected, !query.isEmpty else { found = []; searching = false; return }
                searching = true
                try? await Task.sleep(for: .milliseconds(300)) // debounce typing
                guard !Task.isCancelled else { return }
                let items = (try? await model.jellyfin.search(query)) ?? []
                guard !Task.isCancelled else { return }
                found = items
                searching = false
            }
            .tabChrome()
        }
    }

    private func remember(_ term: String) {
        let others = recent.components(separatedBy: "\n").filter { !$0.isEmpty && $0 != term }
        recent = ([term] + others).prefix(6).joined(separator: "\n")
    }

    private var channelMatches: [Channel] {
        guard scope == .everything else { return [] }
        return model.liveChannels.filter {
            $0.name.localizedCaseInsensitiveContains(query) || ($0.now?.title.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var bookMatches: [ShelfBook] {
        guard scope == .everything else { return [] }
        return model.shelf.all.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) }
    }

    private var libraryMatches: [JellyfinItem] {
        switch scope {
        case .everything: found
        case .video: found.filter { ["Movie", "Series", "Episode"].contains($0.type) }
        case .songs: found.filter { $0.type == "Audio" }
        case .albums: found.filter { $0.type == "MusicAlbum" }
        }
    }

    @ViewBuilder private var matches: some View {
        if !channelMatches.isEmpty {
            Section { ForEach(channelMatches) { channel in
                Button { remember(query); model.watchLive(channel) } label: { ChannelRow(channel: channel) }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Live") }
        }
        if !libraryMatches.isEmpty {
            Section { ForEach(libraryMatches) { item in
                if item.type == "Series" {
                    NavigationLink(value: item) { itemRow(item) }
                } else if item.type == "MusicAlbum" {
                    NavigationLink { JellyfinAlbumView(album: item) } label: { itemRow(item) }
                } else {
                    Button {
                        remember(query)
                        if item.type == "Audio" { model.playJellyfinTracks([item]) } else { model.playJellyfin(item) }
                    } label: { itemRow(item) }.buttonStyle(.plain)
                }
            } } header: { Eyebrow(text: "Library") }
        }
        if !bookMatches.isEmpty {
            Section { ForEach(bookMatches) { book in
                Button { remember(query); model.openBook = book } label: {
                    resultRow(title: book.title, subtitle: book.author, chip: "BOOK")
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Books") }
        }
        if searching {
            ProgressView().frame(maxWidth: .infinity)
        } else if channelMatches.isEmpty && libraryMatches.isEmpty && bookMatches.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func itemRow(_ item: JellyfinItem) -> some View {
        let chips: [String: String] = ["Movie": "FILM", "Series": "SHOW", "Episode": "EPISODE", "MusicAlbum": "ALBUM", "Audio": "SONG"]
        return resultRow(title: item.name, subtitle: item.seriesName ?? "", chip: chips[item.type] ?? "ITEM")
    }

    private func resultRow(title: String, subtitle: String, chip: String) -> some View {
        HStack(spacing: 12) {
            ArtPlaceholder(cornerRadius: 8).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.zCardTitle).foregroundStyle(Palette.textPrimary)
                Text(subtitle).font(.zCaption).foregroundStyle(Palette.textTertiary)
            }
            Spacer()
            TypeChip(text: chip)
        }
        .contentShape(Rectangle())
    }
}
