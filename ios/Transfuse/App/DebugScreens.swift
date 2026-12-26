#if DEBUG
import SwiftUI

/// Debug-only launch hook used by CI to screenshot every screen:
/// `-TFScreen <name>` opens that screen directly (see `DebugScreenView`).
@MainActor
enum DebugLaunch {
    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-TFScreen"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static let tabs: [String: AppTab] = ["home": .home, "library": .library, "live": .live, "audio": .audio, "books": .books, "search": .search]

    /// `-TFServer <url> [-TFServerPassword <password>]` connects to a Transfuse Server (CI runs one).
    static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static func configure(_ model: AppModel) {
        if let server = value(after: "-TFServer") {
            let password = value(after: "-TFServerPassword") ?? ""
            Task { try? await model.server.connect(to: server, password: password) }
        }
        // `-TFJellyfin <url> -TFJellyfinUser <name> -TFJellyfinPassword <password>` (CI's Jellyfin fixture).
        if let jellyfin = value(after: "-TFJellyfin") {
            let user = value(after: "-TFJellyfinUser") ?? "alex"
            let password = value(after: "-TFJellyfinPassword") ?? ""
            Task { try? await model.jellyfin.connect(to: jellyfin, username: user, password: password) }
        }
        guard let screen else { return }
        model.showsProfilePicker = screen == "profiles"
        if let tab = tabs[screen] { model.selectedTab = tab }
        if screen == "kids" { model.profileName = "Riley" }
        if screen == "retro-guide" { model.selectedTab = .live }
        if screen == "retro-guide" || screen == "retro-player" { ThemeSettings.shared.theme = .retromodern }
        else { ThemeSettings.shared.theme = .modern }
    }
}

struct DebugScreenView: View {
    var name: String

    @Environment(AppModel.self) private var model

    var body: some View {
        switch name {
        case "player": PlayerView(video: MockData.neonHarvest)
        case "player-live": PlayerView(video: MockData.playable(for: MockData.featuredLive))
        case "player-skip":
            PlayerView(video: { var v = MockData.coastalLine; v.position = 30; return v }())
        case "retro-player": PlayerView(video: MockData.playable(for: MockData.featuredLive))
        case "multiview": MultiviewView()
        case "remote": RemoteView()
        case "pin": PINEntryView(profile: MockData.profiles[0])
        case "audio-player": AudioNowPlayingView()
        case "podcast": PodcastPlayerView()
        case "lyrics": LyricsView()
        case "sleep": stack { SleepModeSheet(episodeRemaining: 1800) }
        case "subtitles": SubtitlesSheet(title: "Neon Harvest")
        case "airplay": stack { AirPlaySheet() }
        case "reader": ReaderView(book: MockData.books[0])
        case "settings": SettingsView()
        case "sources": SourcesView()
        case "dvr": stack { DVRView() }
        case "conflict": ConflictSheet()
        case "providers": stack { DVRProvidersView() }
        case "nas": stack { AddNASSheet {} }
        case "export": DVRExportSheet(recording: MockData.recordings[0])
        case "program": stack { ProgramInfoView(channel: MockData.featuredLive) }
        case "hub": stack { ChannelHubView(hub: MockData.cbc) }
        case "lineup": stack { ChannelLineupView() }
        case "favorites": stack { ManageFavoritesView() }
        case "station": stack { RadioStationView(station: MockData.radioStations[1]) }
        case "artist": stack { ArtistView() }
        case "coverflow": stack { CoverFlowView() }
        case "playlists": stack { PlaylistsView() }
        case "playlist": stack { PlaylistDetailView(playlist: MockData.playlists[0]) }
        case "smart": stack { SmartPlaylistView() }
        case "tuner": stack { TasteTunerView() }
        case "eq": stack { EqualizerView() }
        case "appearance": stack { AppearanceView() }
        case "devices": stack { DevicesView() }
        case "manage-profiles": stack { ManageProfilesView() }
        // With -TFServer (CI's Transfuse Server fixture):
        case "server": ServerConnectView()
        case "export-server": WithServerRecording { DVRExportSheet(recording: Recording($0)) }
        case "player-server":
            WithServerRecording { recording in
                if let video = model.server.playable(recording) { PlayerView(video: video) }
            }
        case "jellyfin": JellyfinConnectView()
        case "series-jellyfin":
            WithJellyfin { jellyfin in
                if let show = jellyfin.shows.first { stack { JellyfinSeriesView(series: show) } }
            }
        case "movie-jellyfin":
            WithJellyfin { jellyfin in
                if let movie = jellyfin.movies.first(where: { $0.name.hasPrefix("Polyglot") }) ?? jellyfin.movies.first {
                    stack { JellyfinMovieView(movie: movie) }
                }
            }
        case "audio-jellyfin": WithJellyfin { _ in AudioView() }
        case "artist-jellyfin":
            WithJellyfin { _ in MusicArtistDebugView() }
        case "program-server": WithServerLineup { channels in stack { ProgramInfoView(channel: channels[0]) } }
        case "player-live-server": WithServerLineup { _ in LiveTunerDebugView() }
        default: RootView()
        }
    }

    private func stack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack { content().liveDestinations() }
    }
}

/// Waits for the `-TFJellyfin` sign-in.
/// The first album artist's page, once the Audio shelves have loaded.
private struct MusicArtistDebugView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let artist = model.jellyfin.artists.first(where: { $0.name == "Marah Vane" }) ?? model.jellyfin.artists.first {
                NavigationStack { JellyfinArtistView(artist: artist).navigationDestination(for: AudioRoute.self) { AudioDestination(route: $0) } }
            } else {
                ProgressView("Loading artists…")
            }
        }
        .task { await model.jellyfin.refreshMusic() }
    }
}

private struct WithJellyfin<Content: View>: View {
    @ViewBuilder var content: (JellyfinConnection) -> Content
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.usesJellyfin {
            content(model.jellyfin)
        } else {
            ProgressView("Signing in to Jellyfin…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        }
    }
}

/// Waits for the server's channels and guide.
private struct WithServerLineup<Content: View>: View {
    @ViewBuilder var content: ([Channel]) -> Content
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.usesServerLiveTV {
            content(model.liveChannels)
        } else {
            ProgressView("Loading the guide…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        }
    }
}

/// Tunes the first channel through the server, then shows the player.
private struct LiveTunerDebugView: View {
    @Environment(AppModel.self) private var model
    @State private var video: PlayableVideo?
    @State private var failure: String?

    var body: some View {
        Group {
            if let video {
                PlayerView(video: video)
            } else {
                ProgressView(failure ?? "Tuning…").frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.background)
            }
        }
        .task {
            guard let channel = model.liveChannels.first else { return }
            do { video = try await model.server.watchLive(channel) } catch { failure = error.localizedDescription }
        }
    }
}

/// Waits for the `-TFServer` connection, then shows the newest finished recording.
private struct WithServerRecording<Content: View>: View {
    @ViewBuilder var content: (ServerRecording) -> Content
    @Environment(AppModel.self) private var model

    var body: some View {
        if let recording = model.server.library.first(where: \.isFinished) {
            content(recording)
        } else {
            ProgressView("Connecting to Transfuse Server…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        }
    }
}
#endif
