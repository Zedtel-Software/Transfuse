import SwiftUI

/// Unified Home feed (design turn 2a): continue-watching hero, the cross-media
/// "Jump Back In" rail, and "From Your Audio".
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    hero
                    Rail(title: "Jump Back In", tag: "ACROSS ALL MEDIA", items: MockData.jumpBackIn) { item in
                        Button { open(item) } label: { FeedCard(item: item) }
                            .buttonStyle(.plain)
                    }
                    Rail(title: "On Now", items: Array(model.liveChannels.prefix(5))) { channel in
                        Button { model.watchLive(channel) } label: { LiveCard(channel: channel) }
                            .buttonStyle(.plain)
                    }
                    if model.jellyfin.isConnected && !model.jellyfin.albums.isEmpty {
                        Rail(title: "From Your Audio", items: model.jellyfin.albums) { album in
                            NavigationLink(value: AudioRoute.jellyfinAlbum(album)) {
                                AlbumCard(album: model.jellyfin.album(album), size: 104)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Rail(title: "From Your Audio", items: MockData.albums) { album in
                            Button { model.showsAudioPlayer = true } label: { AlbumCard(album: album, size: 104) }
                                .buttonStyle(.plain)
                        }
                    }
                    forYou
                }
                .padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
            .navigationDestination(for: AudioRoute.self) { AudioDestination(route: $0) }
            .tabChrome()
        }
    }

    @ViewBuilder private var hero: some View {
        if model.usesJellyfin, let item = model.jellyfin.continueWatching.first ?? model.jellyfin.nextUp.first ?? model.jellyfin.latestMovies.first {
            jellyfinHero(item)
        } else {
            demoHero
        }
    }

    /// Continue Watching from Jellyfin: the latest thing in progress (or up next).
    private func jellyfinHero(_ item: JellyfinItem) -> some View {
        let resuming = item.resumePosition > 0
        return HeroBackdrop(height: sizeClass == .regular ? 400 : 460, image: model.jellyfin.backdropURL(item)) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: resuming ? "Continue Watching" : item.type == "Episode" ? "Up Next" : "Recently Added",
                        color: Palette.highlight, size: 12)
                    .padding(.bottom, 12)
                Text(item.seriesName ?? item.name)
                    .font(.zHero)
                    .tracking(-1.2)
                    .lineLimit(2)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.bottom, 12)
                Text(item.type == "Episode" ? [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ") : JellyfinConnection.meta(item))
                    .font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                    .padding(.bottom, 14)
                if resuming && item.runtime > 0 {
                    HStack(spacing: 12) {
                        Text(JellyfinConnection.duration(item.resumePosition)).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                        ProgressTrack(value: item.progress, height: 5, glow: true)
                        Text(JellyfinConnection.duration(item.runtime - item.resumePosition)).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    }
                    .frame(maxWidth: 420)
                    .padding(.bottom, 20)
                }
                HStack(spacing: 12) {
                    PrimaryButton(title: resuming ? "Resume" : "Play") { model.playJellyfin(item) }
                    if resuming {
                        GlassButton(title: "From Start", systemImage: "backward.end") { model.playJellyfin(item, fromStart: true) }
                    }
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
        }
    }

    private var demoHero: some View {
        let movie = MockData.featured
        return HeroBackdrop(height: sizeClass == .regular ? 400 : 460) {
            VStack(alignment: .leading, spacing: 0) {
                Eyebrow(text: "Continue Watching", color: Palette.highlight, size: 12)
                    .padding(.bottom, 12)
                Text(movie.title)
                    .font(.zHero)
                    .tracking(-1.2)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.bottom, 12)
                HStack(spacing: 9) {
                    Text(String(movie.year)).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                    Text(movie.runtime).font(.zed(13)).foregroundStyle(Palette.textTertiary)
                    ForEach(movie.formats, id: \.self) { FormatChip(text: $0) }
                }
                .padding(.bottom, 14)
                HStack(spacing: 12) {
                    Text("1:14").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    ProgressTrack(value: 0.62, height: 5, glow: true)
                    Text("44m").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: 420)
                .padding(.bottom, 20)
                HStack(spacing: 12) {
                    PrimaryButton(title: "Resume") { model.play(MockData.neonHarvest) }
                    GlassButton(title: "Details") {}
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
        }
    }

    /// Cross-media For You (design 10a).
    @ViewBuilder private var forYou: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("For You").font(.zed(24, .heavy)).tracking(-0.6).foregroundStyle(Palette.textPrimary)
            Text("Picks drawn from everything you watch, read & hear").font(.zed(13)).foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        VStack(alignment: .leading, spacing: 12) {
            Text("Because you watched \(Text(MockData.featured.title).foregroundStyle(Palette.accent))")
                .font(.zed(16, .bold)).foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(MockData.becauseYouWatched) { movie in
                        Button { model.play(MockData.neonHarvest) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                ArtPlaceholder(cornerRadius: 11, hue: Double(movie.title.count * 37 % 360)).frame(width: 112, height: 168)
                                Text(movie.title).font(.zed(13, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 8)
                                Text(movie.meta).font(.zed(11)).foregroundStyle(Palette.textTertiary).padding(.top, 1)
                            }
                            .frame(width: 112, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
        Rail(title: "Podcasts you may like", items: MockData.podcastPicks, spacing: 12) { pick in
            Button { model.showsPodcastPlayer = true } label: { AlbumCard(album: pick, size: 118) }
                .buttonStyle(.plain)
        }
        Rail(title: "Books to read next", items: MockData.storeBooks, spacing: 12) { book in
            VStack(alignment: .leading, spacing: 0) {
                ArtPlaceholder(cornerRadius: 9, hue: book.hue).frame(width: 80, height: 120)
                Text(book.title).font(.zed(11.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 7)
                Text(book.author).font(.zed(10.5)).foregroundStyle(Palette.textTertiary).padding(.top, 1)
            }
            .frame(width: 80, alignment: .leading)
        }
    }

    private func open(_ item: FeedItem) {
        switch item.kind {
        case .film: model.play(MockData.neonHarvest)
        case .series: model.play(MockData.coastalLine)
        case .live: model.watchLive(MockData.channels[2])
        case .album: model.showsAudioPlayer = true
        case .podcast: model.showsPodcastPlayer = true
        case .book: model.readingBook = MockData.books[0]
        }
    }
}

/// Full-width backdrop that fades into the canvas, with content pinned bottom-leading.
struct HeroBackdrop<Content: View>: View {
    var height: CGFloat
    var label = "SPOTLIGHT BACKDROP"
    /// Real backdrop art (Jellyfin); the design's placeholder otherwise.
    var image: URL? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Palette.heroTop, Palette.heroBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { Stripes(spacing: 18) }
                .overlay(alignment: .topTrailing) {
                    if image == nil {
                        Text(label).font(.mono(10)).foregroundStyle(Palette.artLabel)
                            .padding(.top, 64).padding(.trailing, 20)
                    }
                }
                .overlay {
                    if let image {
                        AsyncImage(url: image) { phase in
                            if let loaded = phase.image { loaded.resizable().scaledToFill() }
                        }
                    }
                }
                .clipped()
            LinearGradient(
                stops: [.init(color: Palette.background, location: 0.05), .init(color: Palette.background.opacity(0.75), location: 0.4), .init(color: .clear, location: 0.7)],
                startPoint: .leading, endPoint: .trailing
            )
            LinearGradient(colors: [Palette.background, .clear], startPoint: .bottom, endPoint: .center)
            content
                .padding(.horizontal, 20)
                .padding(.bottom, 4)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Cards

struct FeedCard: View {
    var item: FeedItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder()
                .frame(width: 212, height: 120)
                .overlay(alignment: .topLeading) {
                    if item.kind == .live { LiveBadge(compact: true).padding(9) }
                }
                .overlay(alignment: .bottom) {
                    if let progress = item.progress { ThumbnailProgress(value: progress) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 8) {
                TypeChip(text: item.kind.rawValue)
                Text(item.title).font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary)
            }
            .padding(.top, 9)
            Text(item.subtitle).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 3)
        }
        .frame(width: 212, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct LiveCard: View {
    var channel: Channel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder()
                .frame(width: 212, height: 120)
                .overlay(alignment: .topLeading) { LiveBadge(compact: true).padding(9) }
                .overlay(alignment: .bottom) { ThumbnailProgress(value: channel.progress, tint: Palette.live) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(channel.label).font(.zed(12, .semibold)).foregroundStyle(Palette.textSecondary).padding(.top, 9)
            Text(channel.now?.title ?? "").font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 2)
        }
        .frame(width: 212, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct AlbumCard: View {
    var album: Album
    var size: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: album.artwork, label: size > 120 ? nil : "1:1", cornerRadius: 10, hue: album.hue)
                .frame(width: size, height: size)
            Text(album.title).font(.zed(size > 120 ? 14 : 12.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 8)
            Text(album.artist).font(.zed(size > 120 ? 12 : 11)).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 1)
        }
        .frame(width: size, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    HomeView().environment(AppModel())
}
