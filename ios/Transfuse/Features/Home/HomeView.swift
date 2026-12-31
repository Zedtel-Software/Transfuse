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
                    if !inProgress.isEmpty {
                        Rail(title: "Continue Watching", items: inProgress.map { model.jellyfin.continueItem($0) }) { item in
                            Button {
                                if let match = inProgress.first(where: { $0.id == item.jellyfinID }) { model.playJellyfin(match) }
                            } label: { ContinueCard(item: item) }
                                .buttonStyle(.plain)
                        }
                    }
                    if model.hasLiveTV {
                        Rail(title: "On Now - TV", items: Array(model.liveChannels.prefix(5))) { channel in
                            Button { model.watchLive(channel) } label: { LiveCard(channel: channel) }
                                .buttonStyle(.plain)
                        }
                    }
                    if !model.radio.stations.isEmpty {
                        Rail(title: "On Now - Radio", items: model.radio.stations) { station in
                            Button { tune(station) } label: { StationCard(station: station) }
                                .buttonStyle(.plain)
                        }
                    }
                    if !listening.isEmpty {
                        Rail(title: "Continue Listening", items: listening) { entry in
                            Button { play(entry) } label: { ListeningCard(entry: entry) }
                                .buttonStyle(.plain)
                        }
                    }
                    if !model.jellyfin.topPicks.isEmpty {
                        Rail(title: "Top Picks", items: model.jellyfin.topPicks) { item in
                            NavigationLink(value: item) { PickCard(item: item, art: model.jellyfin.posterURL(item)) }
                                .buttonStyle(.plain)
                        }
                    }
                    if model.jellyfin.isConnected && !model.jellyfin.albums.isEmpty {
                        Rail(title: "From Your Audio", items: model.jellyfin.albums) { album in
                            NavigationLink(value: AudioRoute.jellyfinAlbum(album)) {
                                AlbumCard(album: model.jellyfin.album(album), size: 104)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !model.jellyfin.isConnected && !model.hasLiveTV && model.radio.stations.isEmpty && inProgress.isEmpty && listening.isEmpty && model.jellyfin.topPicks.isEmpty {
                        ContentUnavailableView("Nothing connected yet", systemImage: "play.tv",
                                               description: Text("Add your Jellyfin or Diffuse server in Settings, under Sources & Integrations."))
                            .padding(.top, 120)
                    }
                }
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .ignoresSafeArea(edges: .top)
            .navigationDestination(for: AudioRoute.self) { AudioDestination(route: $0) }
            .navigationDestination(for: JellyfinItem.self) { JellyfinItemDestination(item: $0) }
            // Progress from your other devices: each time you come to Home, or pull down.
            .task { await model.jellyfin.refresh() }
            .task(id: model.radio.stations.count) { await model.radio.findArtwork() }
            .refreshable { await model.refreshSources() }
            .tabChrome()
        }
    }

    private var inProgress: [JellyfinItem] {
        let resume = model.jellyfin.continueWatching
        return resume + model.jellyfin.nextUp.filter { next in !resume.contains { $0.seriesId != nil && $0.seriesId == next.seriesId } }
    }

    /// Podcasts and Jellyfin audio left part way through.
    private var listening: [Listening] {
        model.podcasts.inProgress.map { episode in
            Listening(id: "podcast:" + episode.id, title: episode.title, subtitle: model.podcasts.show(for: episode)?.title ?? "",
                      art: episode.artwork ?? model.podcasts.show(for: episode)?.artwork,
                      progress: model.podcasts.fraction(episode), source: .podcast(episode))
        } + model.jellyfin.listening.map { item in
            Listening(id: "jellyfin:" + item.id, title: item.name, subtitle: item.albumArtist ?? item.album ?? "",
                      art: model.jellyfin.posterURL(item), progress: item.progress, source: .jellyfin(item))
        }
    }

    private func play(_ entry: Listening) {
        switch entry.source {
        case .podcast(let episode): model.playPodcast(episode)
        case .jellyfin(let item): model.resumeJellyfinAudio(item)
        }
    }

    /// Plays a station, or pauses it if it's the one already on.
    private func tune(_ station: WebRadioStation) {
        if model.audio.currentRadio?.id == station.id { model.audio.toggle() } else { model.playRadio(station) }
    }

    @ViewBuilder private var hero: some View {
        if model.usesJellyfin, let item = model.jellyfin.continueWatching.first ?? model.jellyfin.nextUp.first ?? model.jellyfin.latestMovies.first {
            jellyfinHero(item)
        } else {
            Color.clear.frame(height: 60)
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

}

/// Full-width backdrop that fades into the canvas, with content pinned bottom-leading.
struct HeroBackdrop<Content: View>: View {
    var height: CGFloat
    /// Backdrop art (Jellyfin); a plain gradient without it.
    var image: URL? = nil
    @ViewBuilder var content: Content

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: .bottomLeading) { layers }
    }

    private var layers: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Palette.heroTop, Palette.heroBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { Stripes(spacing: 18) }
                .overlay {
                    if let image {
                        CachedImage(url: image) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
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
    }
}

// MARK: - Cards

/// Something part way through in Continue Listening.
struct Listening: Identifiable {
    enum Source {
        case podcast(PodcastItem)
        case jellyfin(JellyfinItem)
    }
    var id: String
    var title: String
    var subtitle: String
    var art: URL?
    var progress: Double
    var source: Source
}

struct ListeningCard: View {
    var entry: Listening

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: entry.art, cornerRadius: 10)
                .frame(width: 132, height: 132)
                .overlay(alignment: .bottom) { ThumbnailProgress(value: entry.progress) }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(entry.title).font(.zed(12.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 8)
            Text(entry.subtitle).font(.zed(11)).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 1)
        }
        .frame(width: 132, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A station in On Now - Radio.
struct StationCard: View {
    var station: WebRadioStation
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: model.radio.artworkURL(station), cornerRadius: 12, hue: JellyfinConnection.hue(station.name))
                .frame(width: 132, height: 132)
                .overlay {
                    if station.artwork == nil {
                        Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 34)).foregroundStyle(.white)
                    }
                }
                .overlay(alignment: .topLeading) { LiveBadge(compact: true).padding(9) }
            Text(station.name).font(.zed(12.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 8)
            Text(station.genre).font(.zed(11)).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 1)
        }
        .frame(width: 132, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A poster in Top Picks.
struct PickCard: View {
    var item: JellyfinItem
    var art: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: art).frame(width: 138, height: 207)
            Text(item.name).font(.zed(13.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 9)
            Text(item.productionYear.map(String.init) ?? "").font(.zCaption).foregroundStyle(Palette.textTertiary).padding(.top, 2)
        }
        .frame(width: 138, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct LiveCard: View {
    var channel: Channel
    @Environment(AppModel.self) private var model
    @State private var art: URL?

    /// Only when there's no picture of the programme.
    @ViewBuilder private var logo: some View {
        if let logo = channel.logo {
            CachedImage(url: logo) { $0.resizable().scaledToFit().padding(24) } placeholder: { Color.clear }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder()
                .frame(width: 212, height: 120)
                .overlay {
                    if let art {
                        // Guide art is often a poster: show all of it over a filled copy.
                        CachedImage(url: art) { image in
                            ZStack {
                                image.resizable().scaledToFill().frame(width: 212, height: 120).blur(radius: 18).opacity(0.6)
                                image.resizable().scaledToFit()
                            }
                        } placeholder: { logo }
                    } else {
                        logo
                    }
                }
                .frame(width: 212, height: 120)
                .overlay(alignment: .topLeading) { LiveBadge(compact: true).padding(9) }
                .overlay(alignment: .bottom) { ThumbnailProgress(value: channel.progress, tint: Palette.live) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(channel.label).font(.zed(12, .semibold)).foregroundStyle(Palette.textSecondary).padding(.top, 9)
            Text(channel.now?.title ?? "").font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 2)
        }
        .frame(width: 212, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task(id: "\(channel.now?.title ?? "")|\(channel.now?.subtitle ?? "")|\(model.jellyfin.isConnected)") {
            let now = channel.now
            art = nil
            let found = await model.jellyfin.artwork(show: now?.title ?? "", episode: now?.subtitle)
            guard !Task.isCancelled else { return }
            art = found ?? now?.artwork
        }
    }
}

struct AlbumCard: View {
    var album: Album
    var size: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: album.artwork, cornerRadius: 10, hue: album.hue)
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
