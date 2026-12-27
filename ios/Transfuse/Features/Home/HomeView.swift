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
                    if model.usesServerLiveTV {
                        Rail(title: "On Now", items: Array(model.liveChannels.prefix(5))) { channel in
                            Button { model.watchLive(channel) } label: { LiveCard(channel: channel) }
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
                    if !model.jellyfin.isConnected && !model.usesServerLiveTV {
                        ContentUnavailableView("Nothing connected yet", systemImage: "play.tv",
                                               description: Text("Add your Jellyfin or Diffuse server in Settings, under Sources & Integrations."))
                            .padding(.top, 120)
                    }
                }
                .padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
            .navigationDestination(for: AudioRoute.self) { AudioDestination(route: $0) }
            .tabChrome()
        }
    }

    private var inProgress: [JellyfinItem] {
        let resume = model.jellyfin.continueWatching
        return resume + model.jellyfin.nextUp.filter { next in !resume.contains { $0.seriesId != nil && $0.seriesId == next.seriesId } }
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
