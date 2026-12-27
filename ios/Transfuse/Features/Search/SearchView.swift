import SwiftUI

/// Search across every media type. Results come from the mock catalogue for now.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var scope: Scope = .everything
    @State private var found: [JellyfinItem] = []
    @State private var searching = false

    enum Scope: String, CaseIterable, Identifiable {
        case everything = "All", lyrics = "Lyrics", songs = "Songs", artists = "Artists"
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section {
                        ForEach(["Neon Harvest", "Harbor FC", "Marah Vane", "Long Way North"], id: \.self) { term in
                            Button(term) { query = term }
                                .font(.zBody)
                                .foregroundStyle(Palette.textPrimary)
                        }
                    } header: {
                        Eyebrow(text: "Recent")
                    }
                } else if model.jellyfin.isConnected {
                    serverResults
                } else if scope == .lyrics {
                    lyricResults
                } else {
                    results
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Search")
            .searchable(text: $query, prompt: scope == .lyrics ? "Type a lyric you remember" : "Films, channels, music, books")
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

    /// Live channels plus what the Jellyfin server finds.
    @ViewBuilder private var serverResults: some View {
        let q = query.lowercased()
        let channels = model.usesServerLiveTV
            ? model.liveChannels.filter { $0.name.lowercased().contains(q) || ($0.now?.title.lowercased().contains(q) ?? false) }
            : []
        if !channels.isEmpty {
            Section { ForEach(channels) { channel in
                Button { model.watchLive(channel) } label: { ChannelRow(channel: channel) }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Live") }
        }
        if !found.isEmpty {
            Section { ForEach(found) { item in
                if item.type == "Series" {
                    NavigationLink(value: item) { itemRow(item) }
                } else if item.type == "MusicAlbum" {
                    NavigationLink { JellyfinAlbumView(album: item) } label: { itemRow(item) }
                } else {
                    Button {
                        if item.type == "Audio" { model.playJellyfinTracks([item]) } else { model.playJellyfin(item) }
                    } label: { itemRow(item) }.buttonStyle(.plain)
                }
            } } header: { Eyebrow(text: "Library") }
        }
        if searching {
            ProgressView().frame(maxWidth: .infinity)
        } else if channels.isEmpty && found.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func itemRow(_ item: JellyfinItem) -> some View {
        let chips: [String: String] = ["Movie": "FILM", "Series": "SHOW", "Episode": "EPISODE", "MusicAlbum": "ALBUM", "Audio": "SONG"]
        return resultRow(title: item.name, subtitle: item.seriesName ?? "", chip: chips[item.type] ?? "ITEM")
    }

    @ViewBuilder private var results: some View {
        let q = query.lowercased()
        let movies = MockData.movies.filter { $0.title.lowercased().contains(q) }
        let channels = model.liveChannels.filter { $0.name.lowercased().contains(q) || ($0.now?.title.lowercased().contains(q) ?? false) }
        let albums = MockData.albums.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
        let books = MockData.books.filter { $0.title.lowercased().contains(q) || $0.author.lowercased().contains(q) }

        if !channels.isEmpty {
            Section { ForEach(channels) { channel in
                Button { model.watchLive(channel) } label: { ChannelRow(channel: channel) }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Live") }
        }
        if !movies.isEmpty {
            Section { ForEach(movies) { movie in
                Button { model.play(MockData.neonHarvest) } label: {
                    resultRow(title: movie.title, subtitle: movie.meta, chip: "FILM")
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Library") }
        }
        if !albums.isEmpty {
            Section { ForEach(albums) { album in
                Button { model.showsAudioPlayer = true } label: {
                    resultRow(title: album.title, subtitle: album.artist, chip: "ALBUM")
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Audio") }
        }
        if !books.isEmpty {
            Section { ForEach(books) { book in
                Button { model.readingBook = book } label: {
                    resultRow(title: book.title, subtitle: book.author, chip: "BOOK")
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Books") }
        }
        if channels.isEmpty && movies.isEmpty && albums.isEmpty && books.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    /// Search by lyric (design 9a): matching line with the query highlighted.
    @ViewBuilder private var lyricResults: some View {
        let matches = MockData.lyricResults.filter { result in
            query.split(separator: " ").contains { result.hit.localizedCaseInsensitiveContains($0) || result.before.localizedCaseInsensitiveContains($0) }
        }
        Section {
            ForEach(matches) { result in
                Button { model.showsAudioPlayer = true } label: {
                    HStack(spacing: 13) {
                        ArtPlaceholder(cornerRadius: 11).frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(result.title).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text(result.artist).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                            Text("“\(result.before)\(Text(result.hit).font(.zed(12.5, .bold)).foregroundStyle(Palette.accent))\(result.after)”")
                                .font(.zed(12.5).italic())
                                .foregroundStyle(Palette.textSecondary)
                                .lineLimit(1)
                                .padding(.top, 6)
                        }
                        Spacer()
                        Image(systemName: "play.fill").font(.system(size: 12)).frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if matches.isEmpty { ContentUnavailableView.search(text: query) }
        } header: {
            Eyebrow(text: "Matching lyrics · \(matches.count)")
        }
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

#Preview {
    SearchView().environment(AppModel())
}
