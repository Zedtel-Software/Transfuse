import SwiftUI

/// Search: everything, or one kind of thing with its results divided up.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @FocusState private var typing: Bool
    @State private var scope: Scope = .all
    @State private var found = Found()
    @State private var members: [MusicBrainz.Member] = []
    @State private var searching = false
    @State private var quotes: [PinePodsAPI.QuoteHit] = []
    @State private var lines: [ServerQuote] = []
    @AppStorage("recentSearches") private var recent = ""

    /// Alphabetical.
    enum Scope: String, CaseIterable, Identifiable {
        case all = "All", books = "Books", video = "Films & TV", music = "Music", people = "People", podcasts = "Podcasts", quotes = "Quotes"
        var id: Self { self }
    }

    private struct Found {
        var actors: [JellyfinItem] = []
        var episodes: [JellyfinItem] = []
        var films: [JellyfinItem] = []
        var shows: [JellyfinItem] = []
        var albums: [JellyfinItem] = []
        var artists: [JellyfinItem] = []
        var songs: [JellyfinItem] = []
        var isEmpty: Bool { [actors, episodes, films, shows, albums, artists, songs].allSatisfy(\.isEmpty) }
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
            .searchable(text: $query, prompt: "Films, shows, music, podcasts, books")
            .searchFocused($typing)
            // iPad puts the field in the top corner and leaves it shut, so open it here too.
            .task(id: model.selectedTab) {
                guard UIDevice.current.userInterfaceIdiom == .pad, model.selectedTab == .search, query.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(350)) // the field isn't there until the tab has settled
                guard !Task.isCancelled else { return }
                typing = true
            }
            .onSubmit(of: .search) { remember(query) }
            .searchScopes($scope, activation: .onSearchPresentation) {
                ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
            }
            .navigationDestination(for: PodcastRoute.self) { PodcastDestination(route: $0) }
            .navigationDestination(for: JellyfinItem.self) { JellyfinItemDestination(item: $0) }
            .task(id: query) { await searchLibrary() }
            .task(id: scope == .music || scope == .people ? query : "") { await searchMembers() }
            .task(id: shows(.podcasts, .quotes) ? query : "") { await searchQuotes() }
            .task(id: shows(.video, .quotes) ? query : "") { await searchLines() }
            .tabChrome()
        }
    }

    private func searchLibrary() async {
        found = Found()
        guard model.jellyfin.isConnected, !query.isEmpty else { searching = false; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(300)) // debounce typing
        guard !Task.isCancelled else { return }
        let jellyfin = model.jellyfin, term = query
        async let actors = jellyfin.actors(term)
        async let episodes = jellyfin.search(term, type: "Episode")
        async let films = jellyfin.search(term, type: "Movie")
        async let shows = jellyfin.search(term, type: "Series")
        async let albums = jellyfin.search(term, type: "MusicAlbum")
        async let artists = jellyfin.artists(term)
        async let songs = jellyfin.search(term, type: "Audio")
        let result = Found(actors: (try? await actors) ?? [], episodes: (try? await episodes) ?? [],
                           films: (try? await films) ?? [], shows: (try? await shows) ?? [],
                           albums: (try? await albums) ?? [], artists: (try? await artists) ?? [],
                           songs: (try? await songs) ?? [])
        guard !Task.isCancelled else { return }
        found = result
        searching = false
    }

    private func searchQuotes() async {
        quotes = []
        guard shows(.podcasts, .quotes), query.count > 2, model.pinepods.isConfigured else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        let result = (try? await model.pinepods.quotes(query)) ?? []
        guard !Task.isCancelled else { return }
        quotes = result
    }

    /// Film and TV quotes, from a Diffuse server.
    private func searchLines() async {
        lines = []
        guard shows(.video, .quotes), query.count > 2, model.server.isConnected, model.jellyfin.isConnected else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        let result = await model.server.quotes(query)
        guard !Task.isCancelled else { return }
        lines = result
    }

    /// Only under Music: it asks musicbrainz.org.
    private func searchMembers() async {
        members = []
        guard scope == .music || scope == .people, query.count > 2 else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        let result = (try? await MusicBrainz.members(matching: query)) ?? []
        guard !Task.isCancelled else { return }
        members = result
    }

    private func remember(_ term: String) {
        let others = recent.components(separatedBy: "\n").filter { !$0.isEmpty && $0 != term }
        recent = ([term] + others).prefix(6).joined(separator: "\n")
    }

    private func shows(_ scopes: Scope...) -> Bool { scope == .all || scopes.contains(scope) }

    private func has(_ text: String) -> Bool { text.localizedCaseInsensitiveContains(query) }

    private var channelMatches: [Channel] {
        guard shows(.video) else { return [] }
        return model.liveChannels.filter { has($0.name) || has($0.now?.title ?? "") }
    }

    private var bookMatches: [ShelfBook] {
        guard shows(.books) else { return [] }
        return model.shelf.all.filter { has($0.title) || has($0.author) }
    }

    private var podcastMatches: [PodcastShow] {
        guard shows(.podcasts) else { return [] }
        return model.podcasts.shows.filter { has($0.title) || has($0.author) }
    }

    private var episodeMatches: [PodcastItem] {
        guard shows(.podcasts) else { return [] }
        return Array(model.podcasts.latest(limit: 2000).filter { has($0.title) }.prefix(25))
    }

    private var hasResults: Bool {
        if !channelMatches.isEmpty || !bookMatches.isEmpty { return true }
        if !podcastMatches.isEmpty || !episodeMatches.isEmpty { return true }
        if shows(.podcasts, .quotes) && !quotes.isEmpty { return true }
        if shows(.video, .quotes) && !lines.isEmpty { return true }
        if scope == .people { return !found.actors.isEmpty || !found.artists.isEmpty || !members.isEmpty }
        if scope == .all { return !found.isEmpty }
        if scope == .video { return [found.actors, found.episodes, found.films, found.shows].contains { !$0.isEmpty } }
        if scope == .music { return !members.isEmpty || [found.albums, found.artists, found.songs].contains { !$0.isEmpty } }
        return false
    }

    @ViewBuilder private var matches: some View {
        if shows(.books) && !bookMatches.isEmpty {
            Section { ForEach(bookMatches) { book in
                Button { remember(query); model.openBook = book } label: {
                    resultRow(title: book.title, subtitle: book.author, chip: "BOOK")
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Books") }
        }
        if shows(.video, .people) { library("People", found.actors) }
        if scope == .people {
            library("Artists", found.artists)
            bandMembers
        }
        if shows(.video) {
            library("Episodes", found.episodes)
            library("Films", found.films)
        }
        if !channelMatches.isEmpty {
            Section { ForEach(channelMatches) { channel in
                Button { remember(query); model.watchLive(channel) } label: { ChannelRow(channel: channel) }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Live TV") }
        }
        if shows(.video, .quotes) && !lines.isEmpty {
            Section { ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Button { remember(query); model.playQuote(line) } label: {
                    resultRow(title: line.text, subtitle: [line.show, line.title].compactMap { $0 }.joined(separator: " · "), chip: line.start.clock)
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Quotes") }
        }
        if shows(.video) { library("Shows", found.shows) }
        if shows(.music) {
            library("Albums", found.albums)
            library("Artists", found.artists)
            if scope == .music { bandMembers }
            library("Songs", found.songs)
        }
        if !episodeMatches.isEmpty {
            Section { ForEach(episodeMatches) { episode in
                Button { remember(query); model.playPodcast(episode) } label: {
                    resultRow(title: episode.title, subtitle: "", chip: "EPISODE", art: episode.artwork)
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Podcast Episodes") }
        }
        if shows(.podcasts, .quotes) && !quotes.isEmpty {
            ForEach(Array(quotes.enumerated()), id: \.offset) { _, hit in
                Section {
                    ForEach(Array(hit.moments.prefix(3).enumerated()), id: \.offset) { _, moment in
                        Button { remember(query); model.playQuote(hit, at: moment) } label: {
                            resultRow(title: moment.text, subtitle: hit.episode.episodetitle, chip: moment.start?.clock ?? "QUOTE")
                        }.buttonStyle(.plain)
                    }
                } header: { Eyebrow(text: "Said on \(hit.episode.podcastname)") }
            }
        }
        if !podcastMatches.isEmpty {
            Section { ForEach(podcastMatches) { show in
                NavigationLink(value: PodcastRoute.show(show)) {
                    resultRow(title: show.title, subtitle: show.author, chip: "PODCAST", art: show.artwork)
                }
            } } header: { Eyebrow(text: "Podcasts") }
        }
        if searching {
            ProgressView().frame(maxWidth: .infinity)
        } else if !hasResults {
            ContentUnavailableView.search(text: query)
        }
    }

    @ViewBuilder private var bandMembers: some View {
        if !members.isEmpty {
            Section { ForEach(members, id: \.self) { member in
                Button { query = member.band } label: {
                    resultRow(title: member.person, subtitle: "Member of \(member.band)", chip: "MEMBER")
                }.buttonStyle(.plain)
            } } header: { Eyebrow(text: "Band Members · from MusicBrainz") }
        }
    }

    @ViewBuilder private func library(_ title: String, _ items: [JellyfinItem]) -> some View {
        if !items.isEmpty {
            Section { ForEach(items) { item in
                switch item.type {
                case "Series":
                    NavigationLink(value: item) { itemRow(item) }
                case "MusicAlbum":
                    NavigationLink { JellyfinAlbumView(album: item) } label: { itemRow(item) }
                case "Person":
                    NavigationLink { AppearancesView(person: item) } label: { itemRow(item) }
                case "MusicArtist":
                    NavigationLink { ArtistAlbumsView(artist: item) } label: { itemRow(item) }
                default:
                    Button {
                        remember(query)
                        if item.type == "Audio" { model.playJellyfinTracks([item]) } else { model.playJellyfin(item) }
                    } label: { itemRow(item) }.buttonStyle(.plain)
                }
            } } header: { Eyebrow(text: title) }
        }
    }

    private func itemRow(_ item: JellyfinItem) -> some View {
        let chips: [String: String] = ["Movie": "FILM", "Series": "SHOW", "Episode": "EPISODE", "MusicAlbum": "ALBUM", "Audio": "SONG",
                                       "Person": "PERSON", "MusicArtist": "ARTIST"]
        return resultRow(title: item.name, subtitle: item.seriesName ?? "", chip: chips[item.type] ?? "ITEM",
                         art: model.jellyfin.posterURL(item))
    }

    private func resultRow(title: String, subtitle: String, chip: String, art: URL? = nil) -> some View {
        HStack(spacing: 12) {
            RemoteArtwork(url: art, cornerRadius: 8, hue: JellyfinConnection.hue(title)).frame(width: 44, height: 44)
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

/// What an actor is in.
private struct AppearancesView: View {
    var person: JellyfinItem
    @Environment(AppModel.self) private var model
    @State private var items: [JellyfinItem] = []

    var body: some View {
        List(items) { item in
            if item.type == "Series" {
                NavigationLink(value: item) { Text(item.name).font(.zCardTitle) }
            } else {
                Button { model.playJellyfin(item) } label: {
                    VStack(alignment: .leading) {
                        Text(item.name).font(.zCardTitle)
                        Text(item.seriesName ?? item.productionYear.map(String.init) ?? "").font(.zCaption)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(person.name)
        .task { items = (try? await model.jellyfin.appearances(personID: person.id)) ?? [] }
    }
}

private struct ArtistAlbumsView: View {
    var artist: JellyfinItem
    @Environment(AppModel.self) private var model
    @State private var albums: [JellyfinItem] = []

    var body: some View {
        List(albums) { album in
            NavigationLink(album.name) { JellyfinAlbumView(album: album) }
        }
        .navigationTitle(artist.name)
        .task { albums = (try? await model.jellyfin.albums(by: artist)) ?? [] }
    }
}
