import SwiftUI

/// Library (design 1a iPad Library): featured film, Movies posters, Continue Watching.
/// Shows the connected Jellyfin server; the design's demo content otherwise.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var query = ""
    @State private var results: [JellyfinItem] = []

    private var jellyfin: JellyfinConnection { model.jellyfin }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if model.usesJellyfin {
                        jellyfinContent
                    } else {
                        hero
                        if sizeClass == .compact { shelves }
                        Rail(title: "Movies", items: MockData.movies, spacing: 16) { movie in
                            Button { model.play(MockData.neonHarvest) } label: { PosterCard(movie: movie) }
                                .buttonStyle(.plain)
                        }
                        Rail(title: "Continue Watching", items: MockData.continueWatching, spacing: 16) { item in
                            Button { model.play(MockData.neonHarvest) } label: { ContinueCard(item: item) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
            .searchable(text: $query, prompt: model.usesJellyfin ? "Search \(jellyfin.serverName ?? "Jellyfin")" : "Search library")
            .task(id: query) {
                guard model.usesJellyfin, query.count >= 2 else { results = []; return }
                try? await Task.sleep(for: .milliseconds(300)) // debounce typing
                results = (try? await jellyfin.search(query)) ?? []
            }
            .refreshable { await jellyfin.refresh() }
            .navigationDestination(for: AppTab.self) { _ in BooksView(embedded: true) }
            .navigationDestination(for: JellyfinItem.self) { JellyfinItemDestination(item: $0) }
            .navigationDestination(for: JellyfinBrowse.self) { JellyfinBrowseView(browse: $0) }
            .tabChrome()
        }
    }

    // MARK: Jellyfin

    /// Resume first, then what's new, then the whole library.
    private var featured: JellyfinItem? {
        jellyfin.continueWatching.first { $0.type == "Movie" } ?? jellyfin.latestMovies.first ?? jellyfin.movies.first ?? jellyfin.shows.first
    }

    private var upNext: [JellyfinItem] {
        let resume = jellyfin.continueWatching
        return resume + jellyfin.nextUp.filter { next in !resume.contains { $0.seriesId != nil && $0.seriesId == next.seriesId } }
    }

    @ViewBuilder private var jellyfinContent: some View {
        if !query.isEmpty {
            searchResults
        } else {
            if let featured { jellyfinHero(featured) } else { Color.clear.frame(height: 60) }
            if sizeClass == .compact { shelves }
            if !upNext.isEmpty {
                Rail(title: "Continue Watching", items: upNext.map { jellyfin.continueItem($0) }, spacing: 16) { item in
                    Button { play(item.jellyfinID) } label: { ContinueCard(item: item) }
                        .buttonStyle(.plain)
                }
            }
            if !jellyfin.favorites.isEmpty {
                Rail(title: "My List", items: jellyfin.favorites, spacing: 16) { item in
                    if item.type == "Series" || item.type == "Movie" {
                        NavigationLink(value: item) { PosterCard(movie: jellyfin.movie(item)) }
                            .buttonStyle(.plain)
                            .contextMenu { if item.type == "Movie" { playMenu(item) } else { itemMenu(item) } }
                    } else {
                        Button { model.playJellyfin(item) } label: { PosterCard(movie: jellyfin.movie(item)) }
                            .buttonStyle(.plain)
                            .contextMenu { itemMenu(item) }
                    }
                }
            }
            if !jellyfin.latestMovies.isEmpty {
                Rail(title: "Recently Added", items: jellyfin.latestMovies, spacing: 16) { item in
                    NavigationLink(value: item) { PosterCard(movie: jellyfin.movie(item)) }
                        .buttonStyle(.plain)
                        .contextMenu { playMenu(item) }
                }
            }
            if !jellyfin.movies.isEmpty {
                Rail(title: "Movies", tag: "\(jellyfin.movieCount)", items: jellyfin.movies, spacing: 16) {
                    seeAll(JellyfinBrowse(type: "Movie"))
                } cell: { item in
                    NavigationLink(value: item) { PosterCard(movie: jellyfin.movie(item)) }
                        .buttonStyle(.plain)
                        .contextMenu { playMenu(item) }
                }
            }
            if !jellyfin.shows.isEmpty {
                Rail(title: "Shows", tag: "\(jellyfin.showCount)", items: jellyfin.shows, spacing: 16) {
                    seeAll(JellyfinBrowse(type: "Series"))
                } cell: { show in
                    NavigationLink(value: show) { PosterCard(movie: jellyfin.movie(show)) }
                        .buttonStyle(.plain)
                        .contextMenu { itemMenu(show) }
                }
            }
        }
    }

    private func jellyfinHero(_ item: JellyfinItem) -> some View {
        HeroBackdrop(height: sizeClass == .regular ? 360 : 420, image: jellyfin.backdropURL(item)) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: item.resumePosition > 0 ? "Continue Watching" : "Featured \(item.type == "Series" ? "Series" : "Film")",
                        color: Palette.highlight).padding(.bottom, 12)
                Text(item.name).font(.zHero).tracking(-1.2).lineLimit(2).foregroundStyle(Palette.textPrimary).padding(.bottom, 14)
                Text(JellyfinConnection.meta(item)).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary).padding(.bottom, 12)
                if item.resumePosition > 0 && item.runtime > 0 {
                    HStack(spacing: 12) {
                        Text(JellyfinConnection.duration(item.resumePosition)).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                        ProgressTrack(value: item.progress, height: 5, glow: true)
                        Text(JellyfinConnection.duration(item.runtime - item.resumePosition)).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    }
                    .frame(maxWidth: 420)
                    .padding(.bottom, 16)
                }
                HStack(spacing: 11) {
                    if item.type == "Series" {
                        NavigationLink(value: item) {
                            Label("Episodes", systemImage: "list.bullet").font(.zed(15, .semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                        }
                        .buttonStyle(.glassProminent)
                    } else {
                        PrimaryButton(title: item.resumePosition > 0 ? "Resume" : "Play") { model.playJellyfin(item) }
                        if item.resumePosition > 0 {
                            GlassButton(title: "From Start", systemImage: "backward.end") { model.playJellyfin(item, fromStart: true) }
                        }
                    }
                    GlassButton(title: "My List", systemImage: jellyfin.isFavorite(item) ? "checkmark" : "plus") { toggleFavorite(item) }
                }
            }
            .frame(maxWidth: 440, alignment: .leading)
        }
    }

    @ViewBuilder private var searchResults: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(results.isEmpty ? "No matches for “\(query)”" : "Results").font(.zed(20, .bold)).foregroundStyle(Palette.textPrimary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 16)], alignment: .leading, spacing: 18) {
                ForEach(results.filter { $0.type == "Movie" || $0.type == "Series" || $0.type == "Episode" }) { item in
                    if item.type == "Series" || item.type == "Movie" {
                        NavigationLink(value: item) { PosterCard(movie: jellyfin.movie(item)) }.buttonStyle(.plain)
                    } else {
                        Button { model.playJellyfin(item) } label: { PosterCard(movie: jellyfin.movie(item)) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 110)
    }

    private func seeAll(_ browse: JellyfinBrowse) -> some View {
        NavigationLink(value: browse) {
            Text("See All").font(.zed(13.5, .semibold)).foregroundStyle(Palette.highlight)
        }
        .accessibilityLabel("See all \(browse.title.lowercased())")
    }

    private func play(_ id: String?) {
        guard let id, let item = jellyfin.item(withID: id) else { return }
        model.playJellyfin(item)
    }

    @ViewBuilder private func playMenu(_ item: JellyfinItem) -> some View {
        Button { model.playJellyfin(item) } label: { Label(item.resumePosition > 0 ? "Resume" : "Play", systemImage: "play.fill") }
        if item.resumePosition > 0 {
            Button { model.playJellyfin(item, fromStart: true) } label: { Label("Play from Beginning", systemImage: "backward.end") }
        }
        itemMenu(item)
    }

    /// My List and watched state, shared by every Jellyfin poster.
    @ViewBuilder private func itemMenu(_ item: JellyfinItem) -> some View {
        Button { toggleFavorite(item) } label: {
            jellyfin.isFavorite(item) ? Label("Remove from My List", systemImage: "minus.circle") : Label("Add to My List", systemImage: "plus.circle")
        }
        if item.type != "Series" {
            Button {
                Task { try? await jellyfin.setPlayed(item, !item.isPlayed) }
            } label: {
                item.isPlayed ? Label("Mark as Unwatched", systemImage: "eye.slash") : Label("Mark as Watched", systemImage: "eye")
            }
        }
    }

    private func toggleFavorite(_ item: JellyfinItem) {
        Task {
            do { try await jellyfin.toggleFavorite(item) } catch { model.playbackError = error.localizedDescription }
        }
    }

    private var hero: some View {
        let movie = MockData.featured
        return HeroBackdrop(height: sizeClass == .regular ? 360 : 420) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Featured Film", color: Palette.highlight).padding(.bottom, 12)
                Text(movie.title).font(.zHero).tracking(-1.2).foregroundStyle(Palette.textPrimary).padding(.bottom, 14)
                HStack(spacing: 9) {
                    Text(String(movie.year)).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                    Text(movie.runtime).font(.zed(13)).foregroundStyle(Palette.textTertiary)
                    ForEach(movie.formats, id: \.self) { FormatChip(text: $0) }
                }
                .padding(.bottom, 16)
                HStack(spacing: 11) {
                    PrimaryButton(title: "Play") { model.play(MockData.neonHarvest) }
                    GlassButton(title: "My List", systemImage: "plus") {}
                }
            }
            .frame(maxWidth: 440, alignment: .leading)
        }
    }

    /// On iPhone the Books tab is folded into Library, so it gets a shelf here.
    private var shelves: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ShelfChip(title: "Movies", systemImage: "film", selected: true)
                ShelfChip(title: "Shows", systemImage: "tv")
                ShelfChip(title: "Recordings", systemImage: "record.circle")
                NavigationLink(value: AppTab.books) {
                    ShelfChip(title: "Books", systemImage: "book")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
        }
    }
}

struct ShelfChip: View {
    var title: String
    var systemImage: String
    var selected = false

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.zed(13.5, selected ? .semibold : .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(selected ? Palette.primaryButtonText : Palette.textPrimary)
            .background(selected ? Palette.primaryButtonFill : Palette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? .clear : Palette.stroke, lineWidth: 1))
    }
}

struct PosterCard: View {
    var movie: Movie

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: movie.artwork, label: "2:3").frame(width: 138, height: 207)
            Text(movie.title).font(.zed(13.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 9)
            Text(movie.caption).font(.zCaption).foregroundStyle(Palette.textTertiary).padding(.top, 2)
        }
        .frame(width: 138, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ContinueCard: View {
    var item: ContinueItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: item.artwork)
                .frame(width: 230, height: 129)
                .overlay(alignment: .bottom) { ThumbnailProgress(value: item.progress) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(item.title).font(.zed(13.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 9)
            Text(item.subtitle).font(.zCaption).foregroundStyle(Palette.textTertiary).padding(.top, 2)
        }
        .frame(width: 230, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    LibraryView().environment(AppModel())
}
