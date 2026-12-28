import Foundation
import Observation

enum AppTab: Hashable {
    case home, library, live, audio, books, search
}

@MainActor
@Observable
final class AppModel {
    var selectedTab: AppTab = .home
    var profileName = UserDefaults.standard.string(forKey: "profileName") ?? "Me" {
        didSet {
            UserDefaults.standard.set(profileName, forKey: "profileName")
            syncServerProfile()
        }
    }

    /// Video shown in the full-screen player.
    var playingVideo: PlayableVideo?
    /// Real audio (Jellyfin music, …).
    let audio = AudioPlayer()
    /// Audio now playing (drives the mini player and the Now Playing screens).
    var nowPlaying: Track {
        guard var track = audio.current?.track else { return Track(title: "Nothing playing", artist: "", album: "", duration: 0) }
        if audio.duration > 0 { track.duration = audio.duration }
        return track
    }

    var audioPosition: TimeInterval {
        get { audio.position }
        set { audio.seek(to: newValue) }
    }

    var isAudioPlaying: Bool {
        get { audio.isPlaying }
        set { if newValue { audio.play() } else { audio.pause() } }
    }

    var showsAudioPlayer = false

    init() {
        syncServerProfile()
        audio.jellyfin = jellyfin
        let podcasts = podcasts
        let pinepods = pinepods
        audio.onPodcastProgress = { episode, position, duration in
            pinepods.record(episode, position: position, duration: duration)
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
        // With video open, "end of episode" is the video's: the player handles it.
        if sleep.mode == .endOfEpisode && playingVideo != nil { return }
        let endOfEpisode = sleep.mode == .endOfEpisode && audio.hasQueue
        audio.stopsAfterCurrent = endOfEpisode
        guard let endsAt = sleep.endsAt, !endOfEpisode else { return }
        let wait = endsAt.timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        guard !Task.isCancelled, sleep.endsAt == endsAt else { return }
        audio.pause()
        sleep.expire()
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
    let pinepods = PinePodsConnection()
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
                                playbackURL: pinepods.stream(for: episode) ?? (url == episode.audioURL ? nil : url))
    }

    /// Plays a searched quote's episode from just before it was said.
    func playQuote(_ hit: PinePodsAPI.QuoteHit, at moment: PinePodsAPI.Moment) {
        guard let audioURL = URL(string: hit.episode.episodeurl) else { return }
        let known = podcasts.latest(limit: 5000).first { $0.audioURL == audioURL }
        let episode = known ?? PodcastItem(id: hit.episode.episodeurl, feedURL: hit.episode.feedurl.flatMap { URL(string: $0) } ?? audioURL,
                                           title: hit.episode.episodetitle, duration: hit.episode.episodeduration, audioURL: audioURL)
        guard var item = podcastItem(episode) else { return }
        if let start = moment.start { item.startAt = max(start - 3, 0) }
        if known == nil { item.track.artist = hit.episode.podcastname }
        audio.play([item])
        showsPodcastPlayer = true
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
        return false
    }

    func toggleNowPlayingLike() {
        guard let item = audio.currentJellyfinItem else { return }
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

    var showsSettings = false

    let sleep = SleepTimer()
    /// Diffuse (DVR). The DVR screens show demo content until one is connected.
    let server = ServerConnection()
    /// Jellyfin (movies, shows, music). Library and Home show demo content until one is connected.
    let jellyfin = JellyfinConnection()

    // MARK: Live TV

    var favorites: [FavoriteChannel] = AppModel.savedFavorites() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: "favoriteChannels") }
    }
    var showsMultiview = false
    var showsRemote = false
    /// Smart Skip kinds that are skipped without asking. Off by default so the Skip buttons show.
    var autoSkip: Set<SkipSegment.Kind> = []

    // MARK: Audio

    var eqEnabled = UserDefaults.standard.object(forKey: "eqEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(eqEnabled, forKey: "eqEnabled"); applyEQ() }
    }
    var eqPresetName = UserDefaults.standard.string(forKey: "eqPreset") ?? "Flat" {
        didSet { UserDefaults.standard.set(eqPresetName, forKey: "eqPreset") }
    }
    var eqBands: [Double] = (UserDefaults.standard.array(forKey: "eqBands") as? [Double]) ?? Array(repeating: 0, count: 10) {
        didSet { UserDefaults.standard.set(eqBands, forKey: "eqBands"); applyEQ() }
    }
    private func applyEQ() {
        EQSettings.shared.set(eqEnabled ? eqBands : Array(repeating: 0, count: 10))
    }
    var showsPodcastPlayer = false

    func applyEQ(_ preset: EQPreset) {
        eqPresetName = preset.name
        eqBands = preset.bands
    }

    func setBand(_ index: Int, to value: Double) {
        eqBands[index] = min(max(value, -12), 12)
        eqPresetName = "Custom"
    }

    // MARK: Profiles

    var profiles: [Profile] = AppModel.savedProfiles() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: "profiles") }
    }
    /// Shown on launch and from Settings › Switch Profile.
    var showsProfilePicker = AppModel.savedProfiles().count > 1
    var pendingPINProfile: Profile?

    var activeProfile: Profile { profiles.first { $0.name == profileName } ?? profiles.first ?? Self.firstProfile }
    var isKidsMode: Bool { activeProfile.isKid }

    private static func savedFavorites() -> [FavoriteChannel] {
        let data = UserDefaults.standard.data(forKey: "favoriteChannels")
        return data.flatMap { try? JSONDecoder().decode([FavoriteChannel].self, from: $0) } ?? []
    }

    private static let firstProfile = Profile(name: "Me", role: "Owner", hue: 165, isKid: false, hasPIN: false)

    private static func savedProfiles() -> [Profile] {
        let saved = UserDefaults.standard.data(forKey: "profiles").flatMap { try? JSONDecoder().decode([Profile].self, from: $0) }
        return saved?.isEmpty == false ? saved! : [firstProfile]
    }

    /// Push notifications from the Diffuse server.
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
        server.profile = activeProfile.serverName ?? profileName
        if isKidsMode { server.showsEveryone = false }
    }

    /// Renames a profile or changes its picture. False when another profile has the name.
    @discardableResult
    func save(_ changed: Profile, replacing old: Profile) -> Bool {
        var new = changed
        new.name = new.name.trimmingCharacters(in: .whitespaces)
        guard let index = profiles.firstIndex(where: { $0.id == old.id }), !new.name.isEmpty,
              !profiles.enumerated().contains(where: { $0.offset != index && $0.element.name.caseInsensitiveCompare(new.name) == .orderedSame })
        else { return false }
        if new.name != old.name { new.serverName = old.serverName ?? old.name }
        let wasActive = old.name == profileName
        profiles[index] = new
        if wasActive { profileName = new.name }
        return true
    }

    func delete(_ profile: Profile) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == profile.id }
        if profile.name == profileName { profileName = profiles[0].name }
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

    // MARK: Recording what's on

    /// The guide channel and programme behind a live video.
    private func onAir(_ video: PlayableVideo) -> (Channel, Programme)? {
        guard let id = video.liveSession?.channelId,
              let channel = liveChannels.first(where: { $0.serverID == id }),
              let programme = channel.now, programme.serverID != nil else { return nil }
        return (channel, programme)
    }

    func canRecord(_ video: PlayableVideo) -> Bool { onAir(video) != nil }

    func isRecording(_ video: PlayableVideo) -> Bool {
        guard case let (_, programme)? = onAir(video), let id = programme.serverID else { return false }
        return server.recordingForProgramme(id) != nil
    }

    /// Schedules the programme on now with the server, or cancels it.
    func toggleRecording(_ video: PlayableVideo) {
        guard case let (channel, programme)? = onAir(video), let id = programme.serverID else {
            liveError = "The guide has nothing to record for this channel right now."
            return
        }
        Task {
            do {
                if let recording = server.recordingForProgramme(id) {
                    if recording.status == .recording { try await server.stop(recording.id) } else { try await server.cancel(recording.id) }
                } else {
                    try await server.record(programme, on: channel)
                }
            } catch {
                liveError = error.localizedDescription
            }
        }
    }

    // MARK: Live TV source

    /// The connected server's channels and guide.
    var usesServerLiveTV: Bool { server.isConnected && !server.lineup.isEmpty }
    /// An M3U playlist and XMLTV guide work on their own; a connected Diffuse replaces them.
    let iptv = IPTVSource()
    var hasLiveTV: Bool { !liveChannels.isEmpty }
    var liveChannels: [Channel] { usesServerLiveTV ? server.lineup : iptv.lineup }
    var featuredChannel: Channel? { liveChannels.first }
    var guideTimes: [String] { usesServerLiveTV ? server.lineupTimes : iptv.lineupTimes }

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

    /// Plays a searched line from just before it's said.
    func playQuote(_ quote: ServerQuote) {
        guard preparingTitle == nil else { return }
        preparingTitle = quote.title
        Task {
            defer { preparingTitle = nil }
            do {
                playingVideo = try await jellyfin.playable(id: quote.itemId, at: max(quote.start - 3, 0))
            } catch {
                playbackError = "Couldn't play “\(quote.title)”. \(error.localizedDescription)"
            }
        }
    }

    func watchLive(_ channel: Channel) {
        if let url = channel.streamURL {
            let now = channel.now
            playingVideo = PlayableVideo(
                title: now?.title ?? channel.name,
                subtitle: [channel.number, channel.name, now?.time ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                isLive: true, duration: 1, position: 0, programmeStart: ServerConnection.clock(.now), url: url, channelKey: channel.key)
            return
        }
        guard channel.serverID != nil else { return }
        guard tuningChannel == nil else { return }
        tuningChannel = channel.name
        Task {
            defer { tuningChannel = nil }
            do {
                var video = try await server.watchLive(channel)
                video.channelKey = channel.key
                playingVideo = video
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
    /// Goes up each time a timer runs out; the video player pauses when it does.
    private(set) var expirations = 0
    var dontRememberProgress = true

    var isActive: Bool { mode != nil }

    func start(_ mode: Mode, episodeRemaining: TimeInterval) {
        self.mode = mode
        switch mode {
        case .minutes(let minutes): endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        case .endOfEpisode: endsAt = Date().addingTimeInterval(episodeRemaining)
        }
    }

    func expire() {
        expirations += 1
        cancel()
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
