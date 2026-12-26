import SwiftUI

/// Audio tab: music, podcasts and web radio together (design turns 3a + 6a).
struct AudioView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case music = "Music", podcasts = "Podcasts", radio = "Radio"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @State private var segment: Segment = .music
    @State private var creatingPlaylist = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Audio").font(.zLargeTitle).tracking(-0.6).foregroundStyle(Palette.textPrimary)
                        Picker("Section", selection: $segment) {
                            ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 360)
                        Text("Everything you own and follow, in one place")
                            .font(.zed(14)).foregroundStyle(Palette.textTertiary)
                    }
                    .padding(.horizontal, 20)

                    if segment != .radio {
                        NowPlayingStrip().padding(.horizontal, 20)
                    }

                    switch segment {
                    case .music:
                        if model.jellyfin.isConnected { jellyfinMusic } else { music }
                    case .podcasts: PodcastsSection()
                    case .radio: RadioSection()
                    }
                }
                .padding(.vertical, 12)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        NavigationLink(value: AudioRoute.equalizer) { Label("Equalizer", systemImage: "slider.vertical.3") }
                        NavigationLink(value: AudioRoute.tuner) { Label("Tune Your Taste", systemImage: "hand.thumbsup") }
                        NavigationLink(value: AudioRoute.coverFlow) { Label("Cover Flow", systemImage: "square.stack.3d.forward.dottedline") }
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Audio tools")
                }
            }
            .tabChrome()
            .liveDestinations()
            .navigationDestination(for: Playlist.self) { PlaylistDetailView(playlist: $0) }
            .task(id: model.jellyfin.isConnected) { await model.jellyfin.refreshMusic() }
            .refreshable { await model.jellyfin.refreshMusic() }
            .sheet(isPresented: $creatingPlaylist) { AddToPlaylistSheet(items: []) }
        }
    }

    // MARK: Jellyfin music

    private var jellyfin: JellyfinConnection { model.jellyfin }

    /// Followed artists first, then the rest: each gets an instant mix card.
    private var mixArtists: [JellyfinItem] {
        let followed = jellyfin.favoriteMusic.filter { $0.type == "MusicArtist" }
        return Array((followed + jellyfin.artists.filter { a in !followed.contains { $0.id == a.id } }).prefix(8))
    }

    @ViewBuilder private var jellyfinMusic: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { model.shuffleAllSongs() } label: { ShelfChip(title: "Shuffle All", systemImage: "shuffle") }
                NavigationLink(value: AudioRoute.jellyfinSongs(.liked)) {
                    ShelfChip(title: "Liked Songs\(jellyfin.favoriteTracks.isEmpty ? "" : " · \(jellyfin.favoriteTracks.count)")", systemImage: "heart")
                }
                NavigationLink(value: AudioRoute.jellyfinSongs(.recent)) { ShelfChip(title: "Recently Played", systemImage: "clock") }
                Button { creatingPlaylist = true } label: { ShelfChip(title: "New Playlist", systemImage: "plus") }
                NavigationLink(value: AudioRoute.equalizer) { ShelfChip(title: "Equalizer", systemImage: "slider.vertical.3") }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }

        if !mixArtists.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Mixes For You").font(.zed(22, .heavy)).tracking(-0.5).foregroundStyle(Palette.textPrimary)
                Text("Instant mixes from \(jellyfin.serverName ?? "your library")").font(.zed(13)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(mixArtists) { artist in
                        Button { model.startInstantMix(from: artist) } label: {
                            MixCard(mix: Mix(title: "\(artist.name) Mix", subtitle: "Starts with \(artist.name), then more like it",
                                             hue: JellyfinConnection.hue(artist.name)), owner: model.profileName)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            NavigationLink(value: AudioRoute.jellyfinArtist(artist)) { Label("Go to Artist", systemImage: "music.microphone") }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }

        if !jellyfin.recentTracks.isEmpty {
            Rail(title: "Recently Played", items: Array(jellyfin.recentTracks.prefix(16)), spacing: 16) { track in
                Button {
                    let recent = jellyfin.recentTracks
                    model.playJellyfinTracks(recent, startAt: recent.firstIndex { $0.id == track.id } ?? 0)
                } label: {
                    AlbumCard(album: Album(title: track.name, artist: track.albumArtist ?? track.artists?.first ?? "",
                                           hue: JellyfinConnection.hue(track.album ?? track.name), artwork: jellyfin.posterURL(track)), size: 132)
                }
                .buttonStyle(.plain)
            }
        }
        if !jellyfin.albums.isEmpty {
            Rail(title: "Your Albums", tag: jellyfin.serverName?.uppercased(), items: jellyfin.albums, spacing: 18) { album in
                NavigationLink(value: AudioRoute.jellyfinAlbum(album)) { AlbumCard(album: jellyfin.album(album)) }
                    .buttonStyle(.plain)
            }
        }
        if !jellyfin.artists.isEmpty {
            Rail(title: "Artists", tag: "\(jellyfin.artists.count)", items: jellyfin.artists, spacing: 18) { artist in
                NavigationLink(value: AudioRoute.jellyfinArtist(artist)) { ArtistCard(artist: artist) }
                    .buttonStyle(.plain)
            }
        }
        Rail(title: "Playlists", items: jellyfin.playlists, spacing: 16) {
            Button { creatingPlaylist = true } label: {
                Label("New", systemImage: "plus").font(.zed(13.5, .semibold)).foregroundStyle(Palette.highlight)
            }
            .accessibilityLabel("New playlist")
        } cell: { playlist in
            NavigationLink(value: AudioRoute.jellyfinPlaylist(playlist)) {
                AlbumCard(album: Album(title: playlist.name, artist: playlist.childCount.map { "\($0) songs" } ?? "Playlist",
                                       hue: JellyfinConnection.hue(playlist.name), artwork: jellyfin.posterURL(playlist)))
            }
            .buttonStyle(.plain)
        }
        if jellyfin.playlists.isEmpty {
            Text("No playlists yet. Make one here, or with Add to Playlist from any song.")
                .font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.horizontal, 20).padding(.top, -12)
        }
        if !model.podcasts.shows.isEmpty {
            Rail(title: "Podcasts", tag: "FOLLOWING", items: model.podcasts.shows, spacing: 16) { show in
                NavigationLink(value: PodcastRoute.show(show)) { PodcastShowCard(title: show.title, author: show.author, artwork: show.artwork) }
                    .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var music: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                NavigationLink(value: AudioRoute.playlist(MockData.playlists[0])) { ShelfChip(title: "Playlists", systemImage: "music.note.list") }
                NavigationLink(value: AudioRoute.smartPlaylist) { ShelfChip(title: "Smart Playlist", systemImage: "sparkles") }
                NavigationLink(value: AudioRoute.coverFlow) { ShelfChip(title: "Cover Flow", systemImage: "square.stack.3d.forward.dottedline") }
                NavigationLink(value: AudioRoute.artist) { ShelfChip(title: "Marah Vane", systemImage: "person.crop.circle") }
                NavigationLink(value: AudioRoute.tuner) { ShelfChip(title: "Tune Your Taste", systemImage: "hand.thumbsup") }
                NavigationLink(value: AudioRoute.equalizer) { ShelfChip(title: "Equalizer", systemImage: "slider.vertical.3") }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }

        VStack(alignment: .leading, spacing: 4) {
            Text("Made For You").font(.zed(22, .heavy)).tracking(-0.5).foregroundStyle(Palette.textPrimary)
            Text("Mixes refreshed daily from your listening").font(.zed(13)).foregroundStyle(Palette.textSecondary)
        }
        .padding(.horizontal, 20)
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(MockData.madeForYou) { mix in
                    Button { model.showsAudioPlayer = true } label: { MixCard(mix: mix, owner: model.profileName) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollClipDisabled()

        Rail(title: "Because you listened to Marah Vane", items: MockData.becauseYouListened, spacing: 16) { album in
            Button { model.showsAudioPlayer = true } label: { AlbumCard(album: album) }
                .buttonStyle(.plain)
        }
        if model.jellyfin.isConnected && !model.jellyfin.albums.isEmpty {
            Rail(title: "Your Albums", tag: model.jellyfin.serverName?.uppercased(), items: model.jellyfin.albums, spacing: 18) { album in
                NavigationLink(value: AudioRoute.jellyfinAlbum(album)) { AlbumCard(album: model.jellyfin.album(album)) }
                    .buttonStyle(.plain)
            }
        } else {
            Rail(title: "Your Albums", items: MockData.albums, spacing: 18) { album in
                Button { model.showsAudioPlayer = true } label: { AlbumCard(album: album) }
                    .buttonStyle(.plain)
            }
        }
        Rail(title: "Playlists", items: MockData.playlists, spacing: 16) { playlist in
            NavigationLink(value: AudioRoute.playlist(playlist)) {
                AlbumCard(album: Album(title: playlist.title, artist: "\(playlist.count) tracks", hue: playlist.hue))
            }
            .buttonStyle(.plain)
        }
        podcastRail
    }

    private var podcastRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Podcasts").font(.zSection).foregroundStyle(Palette.textPrimary)
                OutlineTag(text: "FOLLOWING", tint: Palette.success)
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(MockData.podcasts) { episode in
                        Button { model.showsPodcastPlayer = true } label: { PodcastCard(episode: episode) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
    }

}

struct MixCard: View {
    var mix: Mix
    var owner: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ArtPlaceholder(cornerRadius: 14, hue: mix.hue)
                .frame(width: 190, height: 190)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MADE FOR \(owner.uppercased())").font(.mono(9)).tracking(1.5).foregroundStyle(.white.opacity(0.7))
                        Text(mix.title).font(.zed(19, .heavy)).tracking(-0.4).foregroundStyle(.white)
                    }
                    .padding(14)
                }
                .shadow(color: .black.opacity(0.3), radius: 17, y: 14)
            Text(mix.subtitle).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
        }
        .frame(width: 190, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Cards

struct NowPlayingStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            RemoteArtwork(url: model.nowPlaying.artwork, hue: 165).frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Eyebrow(text: "Now Playing", color: Palette.highlight, size: 10)
                Text("\(Text(model.nowPlaying.title).font(.zed(17, .bold))) \(Text("— \(model.nowPlaying.artist)").font(.zed(15, .medium)).foregroundStyle(Palette.textSecondary))")
                    .lineLimit(1)
                    .foregroundStyle(Palette.textPrimary)
                if model.audio.isLive {
                    Text(model.audio.streamTitle ?? "Live radio").font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary).padding(.top, 4)
                } else {
                    ProgressTrack(value: model.audioPosition / max(model.nowPlaying.duration, 1), tint: Palette.textPrimary)
                        .frame(maxWidth: 420).padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
            Button { model.isAudioPlaying.toggle() } label: {
                Image(systemName: model.isAudioPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Palette.primaryButtonText)
                    .frame(width: 48, height: 48)
                    .background(Palette.primaryButtonFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isAudioPlaying ? "Pause" : "Play")
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Palette.accent.opacity(0.28), Palette.highlight.opacity(0.12)], startPoint: .leading, endPoint: .trailing),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.openNowPlaying() }
    }
}

struct PodcastCard: View {
    var episode: PodcastEpisode
    var fullWidth = false

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            ArtPlaceholder(cornerRadius: 11, hue: 190).frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(episode.show).font(.zed(14.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text(episode.episode).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 6)
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Palette.textTertiary, lineWidth: 1.5))
                    Text(episode.length).font(.zed(11.5)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    if episode.progress > 0 {
                        ProgressTrack(value: episode.progress, height: 3).frame(maxWidth: 60)
                    }
                }
                .foregroundStyle(Palette.textPrimary)
            }
            if fullWidth { Spacer(minLength: 0) }
        }
        .frame(height: 60)
        .padding(13)
        .frame(width: fullWidth ? nil : 270, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

struct RadioCard: View {
    var station: RadioStation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder(hue: station.hue)
                .aspectRatio(1.6, contentMode: .fit)
                .overlay(alignment: .topLeading) { LiveBadge(compact: true).padding(9) }
                .overlay(alignment: .bottomTrailing) {
                    Label(station.listeners, systemImage: "headphones")
                        .font(.zed(11, .semibold)).foregroundStyle(.white.opacity(0.85)).padding(9)
                }
            Text(station.name).font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 9)
            Text(station.detail).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 2)
            Text(station.nowPlaying).font(.zed(12, .medium)).lineLimit(1).foregroundStyle(Palette.textSecondary).padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Compact now-playing bar in the tab bar's bottom accessory.
struct MiniPlayerBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            RemoteArtwork(url: model.nowPlaying.artwork, cornerRadius: 6, hue: 165).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.nowPlaying.title).font(.zed(13, .semibold)).lineLimit(1)
                Text(model.nowPlaying.artist).font(.zed(11)).lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { model.isAudioPlaying.toggle() } label: {
                Image(systemName: model.isAudioPlaying ? "pause.fill" : "play.fill")
            }
            .accessibilityLabel(model.isAudioPlaying ? "Pause" : "Play")
            Button { model.audio.next() } label: { Image(systemName: "forward.fill") }
                .accessibilityLabel("Next track")
        }
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture { model.openNowPlaying() }
    }
}

#Preview {
    AudioView().environment(AppModel())
}
