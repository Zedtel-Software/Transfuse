import SwiftUI

/// The song lists the Audio tab links to.
enum JellyfinSongList: String, Hashable {
    case liked = "Liked Songs", recent = "Recently Played"
}

/// A Jellyfin song: number or artwork, title, artist, heart, length, and a menu with Play Next,
/// Add to Queue, Add to Playlist, Instant Mix and Go to Artist. Shared by albums, playlists,
/// artists and song lists.
struct JellyfinTrackRow: View {
    var track: JellyfinItem
    /// A track number, else the artwork.
    var number: Int? = nil
    /// Hide the artist when every row has the same one (an album).
    var showsArtist = true
    var isFirst = false
    /// Playlists: removes this entry.
    var onRemove: (() -> Void)? = nil
    var onPlay: () -> Void

    @Environment(AppModel.self) private var model
    @State private var addingToPlaylist = false
    @State private var openArtistID: String?

    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var playing: Bool { model.audio.current?.track.jellyfinID == track.id }

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onPlay) {
                HStack(spacing: 14) {
                    leading
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.name).font(.zed(15, playing ? .bold : .medium)).lineLimit(1)
                            .foregroundStyle(playing ? Palette.accent : Palette.textPrimary)
                        if showsArtist, let artist = track.albumArtist ?? track.artists?.first {
                            Text([artist, track.album].compactMap { $0 }.joined(separator: " · "))
                                .font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(playing ? .isSelected : [])

            Button { toggleLike() } label: {
                Image(systemName: jellyfin.isFavorite(track) ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(jellyfin.isFavorite(track) ? Palette.live : Palette.textTertiary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(jellyfin.isFavorite(track) ? "Unlike \(track.name)" : "Like \(track.name)")

            Text(track.runtime.clock).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textTertiary)

            Menu { menu } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    .frame(width: 30, height: 34)
            }
            .accessibilityLabel("More for \(track.name)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .overlay(alignment: .top) { if !isFirst { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 54) } }
        .contextMenu { menu }
        .sheet(isPresented: $addingToPlaylist) { AddToPlaylistSheet(items: [track]) }
        .navigationDestination(item: $openArtistID) { JellyfinArtistLoader(id: $0) }
    }

    @ViewBuilder private var leading: some View {
        if playing {
            Image(systemName: model.audio.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.zed(13, .semibold)).foregroundStyle(Palette.accent).frame(width: 24)
        } else if let number {
            Text("\(number)").font(.zed(13, .semibold)).foregroundStyle(Palette.textTertiary).frame(width: 24)
        } else {
            RemoteArtwork(url: jellyfin.posterURL(track), cornerRadius: 6, hue: JellyfinConnection.hue(track.album ?? track.name))
                .frame(width: 40, height: 40)
        }
    }

    @ViewBuilder private var menu: some View {
        Button { model.queueJellyfinNext([track]) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { model.queueJellyfinLater([track]) } label: { Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
        Button { addingToPlaylist = true } label: { Label("Add to Playlist…", systemImage: "text.badge.plus") }
        Button { model.startInstantMix(from: track) } label: { Label("Instant Mix", systemImage: "dot.radiowaves.left.and.right") }
        if let artist = track.artistItems?.first ?? track.albumArtists?.first {
            Button { openArtistID = artist.id } label: { Label("Go to \(artist.name)", systemImage: "music.microphone") }
        }
        if let onRemove {
            Button(role: .destructive, action: onRemove) { Label("Remove from Playlist", systemImage: "minus.circle") }
        }
    }

    private func toggleLike() {
        Task {
            do { try await jellyfin.toggleFavorite(track) } catch { model.playbackError = error.localizedDescription }
        }
    }
}

/// Round artist art with the name underneath, for rails.
struct ArtistCard: View {
    var artist: JellyfinItem
    var size: CGFloat = 120

    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            RemoteArtwork(url: model.jellyfin.posterURL(artist), label: String(artist.name.prefix(1)), cornerRadius: size / 2,
                          hue: JellyfinConnection.hue(artist.name))
                .frame(width: size, height: size)
            Text(artist.name).font(.zed(13.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
        }
        .frame(width: size)
        .accessibilityElement(children: .combine)
    }
}

/// An artist: portrait, Play / Instant Mix / Follow, about, top songs and discography.
struct JellyfinArtistView: View {
    var artist: JellyfinItem

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var albums: [JellyfinItem] = []
    @State private var topSongs: [JellyfinItem] = []
    @State private var failure: String?

    private var jellyfin: JellyfinConnection { model.jellyfin }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let overview = artist.overview, !overview.isEmpty {
                    Text(overview).font(.zed(14.5)).lineSpacing(4).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 22)
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                        .padding(.horizontal, 20).padding(.top, 16)
                }
                if !topSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Top Songs")
                        VStack(spacing: 0) {
                            ForEach(Array(topSongs.enumerated()), id: \.element.id) { index, song in
                                JellyfinTrackRow(track: song, isFirst: index == 0) { model.playJellyfinTracks(topSongs, startAt: index) }
                            }
                        }
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                    }
                    .padding(.horizontal, 20).padding(.top, 26)
                }
                if !albums.isEmpty {
                    Rail(title: "Discography", tag: "\(albums.count)", items: albums, spacing: 16, seeAll: true) { album in
                        NavigationLink(value: AudioRoute.jellyfinAlbum(album)) { AlbumCard(album: jellyfin.album(album), size: 132) }
                            .buttonStyle(.plain)
                    }
                    .padding(.top, 26)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task(id: artist.id) {
            do {
                albums = try await jellyfin.albums(by: artist)
                topSongs = try await jellyfin.topSongs(by: artist)
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color.tile(hue: JellyfinConnection.hue(artist.name), brightness: 0.45), Palette.background],
                           startPoint: .topLeading, endPoint: .bottom)
                .frame(height: 320)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 24) { portrait; nameBlock; Spacer(); actions }
                VStack(alignment: .leading, spacing: 16) { HStack(alignment: .bottom, spacing: 18) { portrait; nameBlock }; actions }
            }
            .padding(.horizontal, 20)
        }
    }

    private var portrait: some View {
        let size: CGFloat = sizeClass == .regular ? 150 : 110
        return RemoteArtwork(url: jellyfin.posterURL(artist), label: String(artist.name.prefix(1)), cornerRadius: size / 2,
                             hue: JellyfinConnection.hue(artist.name))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 2))
            .shadow(color: .black.opacity(0.4), radius: 20, y: 20)
            .accessibilityHidden(true)
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Artist", color: Palette.textSecondary)
            Text(artist.name).font(.zed(sizeClass == .regular ? 46 : 34, .heavy)).tracking(-1.2).lineLimit(2).foregroundStyle(Palette.textPrimary)
            Text([albums.isEmpty ? nil : "\(albums.count) album\(albums.count == 1 ? "" : "s")", artist.genres?.prefix(2).joined(separator: " / ")]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.zed(13.5)).foregroundStyle(Palette.textSecondary)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            PrimaryButton(title: "Play") { model.playJellyfinTracks(topSongs) }.disabled(topSongs.isEmpty)
            GlassButton(title: "Mix", systemImage: "dot.radiowaves.left.and.right") { model.startInstantMix(from: artist) }
            GlassButton(title: jellyfin.isFavorite(artist) ? "Following" : "Follow", systemImage: jellyfin.isFavorite(artist) ? "checkmark" : "plus") {
                Task {
                    do { try await jellyfin.toggleFavorite(artist) } catch { model.playbackError = error.localizedDescription }
                }
            }
        }
    }
}

/// Resolves an artist id (from a song's menu) to the artist page.
struct JellyfinArtistLoader: View {
    var id: String

    @Environment(AppModel.self) private var model
    @State private var artist: JellyfinItem?
    @State private var failure: String?

    var body: some View {
        Group {
            if let artist {
                JellyfinArtistView(artist: artist)
            } else if let failure {
                ContentUnavailableView("Artist unavailable", systemImage: "music.microphone", description: Text(failure))
            } else {
                ProgressView()
            }
        }
        .task(id: id) {
            do { artist = try await model.jellyfin.artist(withID: id) } catch { failure = error.localizedDescription }
        }
    }
}

/// A Jellyfin playlist: play, shuffle, mix, remove songs, delete.
struct JellyfinPlaylistView: View {
    var playlist: JellyfinItem

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [JellyfinItem] = []
    @State private var failure: String?
    @State private var confirmingDelete = false

    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var totalTime: TimeInterval { entries.reduce(0) { $0 + $1.runtime } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionHeader(eyebrow: "Playlist", title: playlist.name, hue: JellyfinConnection.hue(playlist.name),
                                 subtitle: Text("\(entries.count) song\(entries.count == 1 ? "" : "s")\(totalTime > 0 ? " · \(JellyfinConnection.duration(totalTime))" : "")")) {
                    RemoteArtwork(url: jellyfin.posterURL(playlist), cornerRadius: 16, hue: JellyfinConnection.hue(playlist.name))
                } action: {
                    model.playJellyfinTracks(entries)
                }
                HStack(spacing: 11) {
                    GlassButton(title: "Shuffle", systemImage: "shuffle") { model.playJellyfinTracks(entries, shuffled: true) }
                    GlassButton(title: "Mix", systemImage: "dot.radiowaves.left.and.right") { model.startInstantMix(from: playlist) }
                }
                .disabled(entries.isEmpty)
                .padding(.top, 18)
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live).padding(.top, 14)
                }
                if entries.isEmpty && failure == nil {
                    Text("No songs yet. Use Add to Playlist from any song's menu.")
                        .font(.zed(14)).foregroundStyle(Palette.textSecondary).padding(.top, 22)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                            JellyfinTrackRow(track: entry, isFirst: index == 0, onRemove: { remove(entry) }) {
                                model.playJellyfinTracks(entries, startAt: index)
                            }
                        }
                    }
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                    .padding(.top, 22)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete Playlist", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Playlist options")
            }
        }
        .confirmationDialog("Delete “\(playlist.name)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                Task {
                    do {
                        try await jellyfin.delete(playlist: playlist)
                        dismiss()
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            }
        } message: {
            Text("The playlist is removed from Jellyfin for every device. The songs stay in your library.")
        }
        .task(id: playlist.id) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            entries = try await jellyfin.playlistItems(playlist)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func remove(_ entry: JellyfinItem) {
        Task {
            do {
                try await jellyfin.remove([entry], from: playlist)
                await load()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// Liked Songs and Recently Played.
struct JellyfinSongsView: View {
    var list: JellyfinSongList

    @Environment(AppModel.self) private var model

    private var songs: [JellyfinItem] {
        switch list {
        case .liked: model.jellyfin.favoriteTracks
        case .recent: model.jellyfin.recentTracks
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 11) {
                    PrimaryButton(title: "Play") { model.playJellyfinTracks(songs) }
                    GlassButton(title: "Shuffle", systemImage: "shuffle") { model.playJellyfinTracks(songs, shuffled: true) }
                }
                .disabled(songs.isEmpty)
                if songs.isEmpty {
                    Text(list == .liked ? "Tap the heart on any song to add it here." : "Songs you play show up here.")
                        .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                            JellyfinTrackRow(track: song, isFirst: index == 0) { model.playJellyfinTracks(songs, startAt: index) }
                        }
                    }
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(list.rawValue)
        .task { await model.jellyfin.refreshMusic() }
        .refreshable { await model.jellyfin.refreshMusic() }
    }
}

/// Picks a playlist for `items`, or makes a new one with them.
struct AddToPlaylistSheet: View {
    var items: [JellyfinItem]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var working = false
    @State private var message: String?

    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var subject: String { items.count == 1 ? "“\(items[0].name)”" : "\(items.count) songs" }

    var body: some View {
        NavigationStack {
            List {
                Section("New Playlist") {
                    HStack {
                        TextField("Name", text: $newName).submitLabel(.done).onSubmit(create)
                        Button("Create", action: create)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || working)
                    }
                }
                if !jellyfin.playlists.isEmpty && !items.isEmpty {
                    Section("Add to") {
                        ForEach(jellyfin.playlists) { playlist in
                            Button { add(to: playlist) } label: {
                                HStack(spacing: 12) {
                                    RemoteArtwork(url: jellyfin.posterURL(playlist), cornerRadius: 8, hue: JellyfinConnection.hue(playlist.name))
                                        .frame(width: 40, height: 40)
                                    Text(playlist.name).foregroundStyle(Palette.textPrimary)
                                    Spacer()
                                    if let count = playlist.childCount { Text("\(count)").foregroundStyle(Palette.textTertiary) }
                                }
                            }
                            .disabled(working)
                        }
                    }
                }
                if let message {
                    Text(message).font(.zCaption).foregroundStyle(Palette.textSecondary)
                }
            }
            .navigationTitle(items.isEmpty ? "New Playlist" : "Add \(subject)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
            .task { if jellyfin.playlists.isEmpty { await jellyfin.refreshMusic() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        working = true
        Task {
            defer { working = false }
            do {
                try await jellyfin.createPlaylist(named: name, with: items)
                dismiss()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func add(to playlist: JellyfinItem) {
        working = true
        Task {
            defer { working = false }
            do {
                let added = try await jellyfin.add(items, to: playlist)
                if added == 0 {
                    message = "Already in “\(playlist.name)”."
                } else {
                    dismiss()
                }
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
