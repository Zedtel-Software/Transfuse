import Foundation
import Observation

enum AppTab: Hashable {
    case home, library, live, audio, books, search
}

@MainActor
@Observable
final class AppModel {
    var selectedTab: AppTab = .home
    var profileName = "Alex" {
        didSet { syncServerProfile() }
    }

    /// Video shown in the full-screen player.
    var playingVideo: PlayableVideo?
    /// Real audio (Jellyfin music, …). Until something is queued, the design's demo track shows.
    let audio = AudioPlayer()
    private var demoTrack: Track = MockData.nowPlayingTrack
    private var demoPosition: TimeInterval = 98
    private var demoPlaying = true

    /// Audio now playing (drives the mini player and the Now Playing screens).
    var nowPlaying: Track {
        get {
            guard var track = audio.current?.track else { return demoTrack }
            if audio.duration > 0 { track.duration = audio.duration }
            return track
        }
        set { demoTrack = newValue }
    }

    var audioPosition: TimeInterval {
        get { audio.hasQueue ? audio.position : demoPosition }
        set { if audio.hasQueue { audio.seek(to: newValue) } else { demoPosition = newValue } }
    }

    var isAudioPlaying: Bool {
        get { audio.hasQueue ? audio.isPlaying : demoPlaying }
        set {
            if audio.hasQueue {
                if newValue { audio.play() } else { audio.pause() }
            } else {
                demoPlaying = newValue
            }
        }
    }

    var showsAudioPlayer = false

    init() {
        syncServerProfile()
        audio.jellyfin = jellyfin
        let podcasts = podcasts
        audio.onPodcastProgress = { episode, position, duration in
            podcasts.saveProgress(episode, position: position, duration: duration)
        }
        let sleep = sleep
        audio.onStoppedForSleep = { sleep.cancel() }
        let server = server
        podcasts.relay = { url, exit in server.relayURL(url, exit: exit) }
        radio.relay = { url, exit in server.relayURL(url, exit: exit) }
    }

    /// Sleep Mode for audio: pauses when the timer runs out, or stops at the end of the current
    /// episode or song (whatever the speed). Restarted whenever the timer changes.
    func enforceSleepTimer() async {
        let endOfEpisode = sleep.mode == .endOfEpisode && audio.hasQueue
        audio.stopsAfterCurrent = endOfEpisode
        guard let endsAt = sleep.endsAt, !endOfEpisode else { return }
        let wait = endsAt.timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        guard !Task.isCancelled, sleep.endsAt == endsAt else { return }
        audio.pause()
        sleep.cancel()
    }

    // MARK: Metadata & scrobbling

    /// Trakt account: scrobbles what's played.
    let trakt = TraktConnection()
    /// TheTVDB matches for DVR recordings (artwork, episode names).
    let tvdb = TVDBMetadata()
    /// OpenSubtitles: subtitles for anything played.
    let openSubtitles = OpenSubtitlesConnection()

    // MARK: Books

    /// Calibre (or another OPDS library) to browse and download from.
    let calibre = CalibreConnection()
    /// Books on this device and where you are in them.
    let shelf = BookShelf()
    /// The downloaded book open in the reader.
    var openBook: ShelfBook?
    /// Catalog entry ids downloading now.
    var downloadingBooks: Set<String> = []

    /// The shelf copy of a catalog book, if it's been downloaded.
    func shelfBook(for entry: OPDSEntry) -> ShelfBook? { shelf.book(entry.id) }

    /// Downloads a book (EPUB, else PDF) with its cover to the shelf and opens it.
    func downloadAndRead(_ entry: OPDSEntry) {
        if let book = shelfBook(for: entry) { openBook = book; return }
        guard let file = entry.readable else {
            playbackError = "\(entry.title) has no EPUB or PDF in your library. Convert it in Calibre first."
            return
        }
        downloadingBooks.insert(entry.id)
        Task {
            defer { downloadingBooks.remove(entry.id) }
            do {
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: temp) } // gone already once it's on the shelf
                try await calibre.download(file.url, to: temp)
                var cover: Data?
                if let art = entry.cover ?? entry.thumbnail { cover = await calibre.image(art) }
                openBook = try shelf.add(file: temp, id: entry.id, title: entry.title, author: entry.author, format: file.format,
                                         source: calibre.name, cover: cover)
            } catch {
                playbackError = "Couldn't download \(entry.title). \(error.localizedDescription)"
            }
        }
    }

    // MARK: Radio

    /// Web radio stations added by their stream links.
    let radio = RadioLibrary()

    /// Tunes a station (reading its playlist first, through its VPN exit when it has one).
    func playRadio(_ station: WebRadioStation) {
        tuningChannel = station.name
        Task {
            defer { tuningChannel = nil }
            do {
                let resolved = try await radio.resolve(station)
                let host = station.streamURL.host ?? ""
                let track = Track(title: station.name, artist: station.genre.isEmpty ? host : station.genre, album: "Radio",
                                  duration: 0, artwork: station.artwork)
                audio.play([AudioPlayer.Item(track: track, source: .radio(station), playbackURL: resolved.url)])
            } catch {
                playbackError = "Couldn't tune \(station.name). \(error.localizedDescription)"
            }
        }
    }

    // MARK: Podcasts

    /// Followed podcasts, episodes and resume points.
    let podcasts = PodcastLibrary()
    /// Apple Podcasts search and charts, for the user's region.
    let podcastDirectory = PodcastDirectory()

    /// The player item for an episode; nil (with an error shown) when its show is routed
    /// through a VPN exit that isn't available, so it never plays without the VPN.
    private func podcastItem(_ episode: PodcastItem) -> AudioPlayer.Item? {
        let url: URL
        do {
            url = try podcasts.playbackURL(episode)
        } catch {
            playbackError = error.localizedDescription
            return nil
        }
        let show = podcasts.show(for: episode)
        let track = Track(title: episode.title, artist: show?.title ?? "", album: show?.title ?? "",
                          duration: episode.duration ?? 0, artwork: episode.artwork ?? show?.artwork)
        return AudioPlayer.Item(track: track, source: .podcast(episode), startAt: podcasts.resumePosition(episode),
                                playbackURL: url == episode.audioURL ? nil : url)
    }

    /// Plays an episode from where you left off and opens the podcast player.
    func playPodcast(_ episode: PodcastItem) {
        guard let item = podcastItem(episode) else { return }
        audio.play([item])
        showsPodcastPlayer = true
    }

    func queuePodcastNext(_ episode: PodcastItem) { podcastItem(episode).map { audio.playNext([$0]) } }
    func queuePodcastLater(_ episode: PodcastItem) { podcastItem(episode).map { audio.addToQueue([$0]) } }

    /// The mini player and Now Playing strip open the player that fits what's playing.
    func openNowPlaying() {
        if audio.currentPodcast != nil { showsPodcastPlayer = true } else { showsAudioPlayer = true }
    }

    /// Up Next: replaces the player with the next episode (from its start).
    func playJellyfinNext(_ id: String) {
        Task {
            do {
                playingVideo = try await jellyfin.playableNext(id)
            } catch {
                playbackError = "Couldn't start the next episode. \(error.localizedDescription)"
            }
        }
    }

    // MARK: Jellyfin music

    private func queueItems(_ items: [JellyfinItem]) -> [AudioPlayer.Item] {
        items.map { AudioPlayer.Item(track: jellyfin.track($0), source: .jellyfin($0)) }
    }

    /// Play Next / Add to Queue from a song's menu.
    func queueJellyfinNext(_ items: [JellyfinItem]) { audio.playNext(queueItems(items)) }
    func queueJellyfinLater(_ items: [JellyfinItem]) { audio.addToQueue(queueItems(items)) }

    /// A station seeded from a song, album, artist or playlist.
    func startInstantMix(from item: JellyfinItem) {
        preparingTitle = "\(item.name) Mix"
        Task {
            defer { preparingTitle = nil }
            do {
                let mix = try await jellyfin.instantMix(from: item)
                guard !mix.isEmpty else { throw ServerError(status: 0, message: "Jellyfin found nothing to mix with it yet.") }
                playJellyfinTracks(mix)
            } catch {
                playbackError = "Couldn't start the mix. \(error.localizedDescription)"
            }
        }
    }

    /// Every song in the library, shuffled.
    func shuffleAllSongs() {
        preparingTitle = "Shuffle All"
        Task {
            defer { preparingTitle = nil }
            do {
                playJellyfinTracks(try await jellyfin.shuffledSongs())
            } catch {
                playbackError = "Couldn't shuffle your library. \(error.localizedDescription)"
            }
        }
    }

    /// The heart in Now Playing: a Jellyfin favourite for Jellyfin songs, the demo likes otherwise.
    var isNowPlayingLiked: Bool {
        if let item = audio.currentJellyfinItem { return jellyfin.isFavorite(item) }
        return likedTracks.contains(nowPlaying.title)
    }

    func toggleNowPlayingLike() {
        guard let item = audio.currentJellyfinItem else { return toggleLike(nowPlaying.title) }
        Task {
            do { try await jellyfin.toggleFavorite(item) } catch { playbackError = error.localizedDescription }
        }
    }

    /// Plays Jellyfin tracks (an album, a playlist…) from `start`, and opens Now Playing.
    func playJellyfinTracks(_ items: [JellyfinItem], startAt start: Int = 0, shuffled: Bool = false) {
        var queue = queueItems(items)
        var first = start
        if shuffled {
            queue.shuffle()
            first = 0
        }
        audio.play(queue, startAt: first)
        showsAudioPlayer = true
    }

    var readingBook: Book?
    var showsSettings = false

    let sleep = SleepTimer()
    /// Transfuse Server (DVR). The DVR screens show demo content until one is connected.
    let server = ServerConnection()
    /// Jellyfin (movies, shows, music). Library and Home show demo content until one is connected.
    let jellyfin = JellyfinConnection()

    // MARK: Live TV

    var showsMultiview = false
    var showsRemote = false
    /// Multiview setting: promoting a feed also moves audio to it (design 19a).
    var audioFollowsMain = true
    var duckOthers = true
    var favorites = MockData.favorites
    var recordingSeries: Set<String> = []
    /// Smart Skip kinds that are skipped without asking. Off by default so the Skip buttons show.
    var autoSkip: Set<SkipSegment.Kind> = []

    // MARK: Audio

    var likedTracks: Set<String> = ["Harbor Lights", "Amber Route"]
    var eqEnabled = true
    var eqPresetName = "Custom"
    var eqBands: [Double] = [3, 5, 2, -1, 0, 2, 4, 3, 1, -2]
    var showsPodcastPlayer = false

    func applyEQ(_ preset: EQPreset) {
        eqPresetName = preset.name
        eqBands = preset.bands
    }

    func setBand(_ index: Int, to value: Double) {
        eqBands[index] = min(max(value, -12), 12)
        eqPresetName = "Custom"
    }

    func toggleLike(_ title: String) {
        if likedTracks.contains(title) { likedTracks.remove(title) } else { likedTracks.insert(title) }
    }

    // MARK: Profiles

    var profiles = MockData.profiles
    /// Shown on launch and from Settings › Switch Profile.
    var showsProfilePicker = true
    var pendingPINProfile: Profile?

    var activeProfile: Profile { profiles.first { $0.name == profileName } ?? profiles[0] }
    var isKidsMode: Bool { activeProfile.isKid }

    /// Push notifications from the Transfuse Server.
    let push = PushNotifications.shared

    /// A tapped notification: a finished recording plays; otherwise Live TV opens (DVR).
    func openNotification(_ opened: PushNotifications.Opened) {
        push.opened = nil
        if opened.event == "finished", let recording = server.recording(opened.recordingID), var video = server.playable(recording) {
            video.identity = tvdb.match(title: recording.title, airDate: recording.start)?.identity
            play(video)
        } else {
            selectedTab = .live
        }
    }

    /// New recordings belong to the active profile; kids only ever see theirs and everyone's.
    private func syncServerProfile() {
        server.profile = profileName
        if isKidsMode { server.showsEveryone = false }
    }

    func choose(_ profile: Profile) {
        if profile.hasPIN {
            pendingPINProfile = profile
        } else {
            profileName = profile.name
            showsProfilePicker = false
        }
    }

    func unlock(_ profile: Profile) {
        profileName = profile.name
        pendingPINProfile = nil
        showsProfilePicker = false
    }

    func play(_ video: PlayableVideo) { playingVideo = video }

    // MARK: Live TV source

    /// The connected server's channels and guide, or the design's demo lineup.
    var usesServerLiveTV: Bool { server.isConnected && !server.lineup.isEmpty }
    var liveChannels: [Channel] { usesServerLiveTV ? server.lineup : MockData.channels }
    var featuredChannel: Channel { liveChannels.first ?? MockData.featuredLive }
    var guideTimes: [String] { usesServerLiveTV ? server.lineupTimes : MockData.guideTimes }

    /// Channel being tuned on the server (the player opens once video is ready).
    var tuningChannel: String?
    var liveError: String?
    /// Jellyfin item whose stream is being prepared.
    var preparingTitle: String?
    var playbackError: String?

    /// Library and Home use Jellyfin once it has something to show.
    var usesJellyfin: Bool { jellyfin.isConnected && !(jellyfin.movies.isEmpty && jellyfin.shows.isEmpty) }

    /// Plays a Jellyfin movie or episode, resuming where it was left (unless `fromStart`).
    func playJellyfin(_ item: JellyfinItem, fromStart: Bool = false) {
        guard preparingTitle == nil else { return }
        preparingTitle = item.name
        Task {
            defer { preparingTitle = nil }
            do {
                playingVideo = try await jellyfin.playable(item, fromStart: fromStart)
            } catch {
                playbackError = "Couldn't play “\(item.name)”. \(error.localizedDescription)"
            }
        }
    }

    func watchLive(_ channel: Channel) {
        guard channel.serverID != nil else {
            playingVideo = MockData.playable(for: channel)
            return
        }
        guard tuningChannel == nil else { return }
        tuningChannel = channel.name
        Task {
            defer { tuningChannel = nil }
            do {
                playingVideo = try await server.watchLive(channel)
            } catch let error as ServerError where error.status == 409 {
                liveError = "All \(server.tuners) tuners are busy recording or showing live TV. Stop one to watch \(channel.name)."
            } catch {
                liveError = "Couldn't tune \(channel.name). \(error.localizedDescription)"
            }
        }
    }
}

/// Sleep Mode: stop playback after a delay and, optionally, keep progress at the
/// last moment the viewer was active instead of where playback stopped.
@MainActor
@Observable
final class SleepTimer {
    enum Mode: Hashable {
        case minutes(Int)
        case endOfEpisode
    }

    private(set) var mode: Mode?
    private(set) var endsAt: Date?
    var dontRememberProgress = true

    var isActive: Bool { mode != nil }

    func start(_ mode: Mode, episodeRemaining: TimeInterval) {
        self.mode = mode
        switch mode {
        case .minutes(let minutes): endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        case .endOfEpisode: endsAt = Date().addingTimeInterval(episodeRemaining)
        }
    }

    func cancel() {
        mode = nil
        endsAt = nil
    }

    func remaining(at date: Date) -> TimeInterval {
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSince(date))
    }
}

extension TimeInterval {
    /// "44:38" or "1:13:22".
    var clock: String {
        let total = Int(self.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
