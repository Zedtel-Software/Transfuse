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
    /// What was chosen for the next launch.
    var chosenMode = UserDefaults.standard.string(forKey: "diffuseMode") {
        didSet { UserDefaults.standard.set(chosenMode, forKey: "diffuseMode") }
    }
    /// What this launch is doing.
    private(set) var diffuseMode = DiffuseMode.dvr
    /// Everything comes from Diffuse: it's the chosen mode and Diffuse answered at launch.
    private(set) var fromDiffuse = false
    @ObservationIgnored private var resolvedSources = false

    /// Connects each kind of source once per launch: Diffuse's, or your own when it can't be
    /// reached or is only the DVR. Never both.
    func resolveSources() async {
        await syncProfiles()
        // Still waiting for Diffuse's password: decide once it's in.
        guard !resolvedSources, server.state != .needsPassword else { return }
        // Nothing to decide until there's an address, or you've said there won't be one.
        guard server.baseURL != nil || chosenMode == DiffuseMode.off.rawValue else { return }
        resolvedSources = true
        let last = Self.stored("diffuseSources")
        var own = Self.stored("ownSources")
        // Whatever is connected and didn't come from Diffuse is yours.
        func mine<T: Equatable>(_ current: T?, _ theirs: T?, _ kept: T?) -> T? {
            current == nil ? nil : current == theirs ? kept : current
        }
        own.jellyfin = mine(jellyfin.shared, last.jellyfin, own.jellyfin)
        own.calibre = mine(calibre.shared, last.calibre, own.calibre)
        own.pinepods = mine(pinepods.shared, last.pinepods, own.pinepods)
        Self.store(own, "ownSources")
        let hasOwn = own.jellyfin != nil || own.calibre != nil || own.pinepods != nil || iptv.isConfigured
        diffuseMode = DiffuseMode.initial(saved: chosenMode, hasOwnSources: hasOwn)
        server.dvrOnly = diffuseMode != .provider
        guard diffuseMode == .provider, let theirs = try? await server.sources() else {
            // Let go of what Diffuse was providing that you have no address of your own for.
            if own.jellyfin == nil, last.jellyfin != nil, jellyfin.shared == last.jellyfin { await jellyfin.disconnect() }
            if own.calibre == nil, last.calibre != nil, calibre.shared == last.calibre { calibre.disconnect() }
            if own.pinepods == nil, last.pinepods != nil, pinepods.shared == last.pinepods { pinepods.disconnect(podcasts) }
            return await apply(own)
        }
        fromDiffuse = true
        Self.store(theirs, "diffuseSources")
        var chosen = own
        chosen.jellyfin = theirs.jellyfin ?? own.jellyfin
        chosen.calibre = theirs.calibre ?? own.calibre
        chosen.pinepods = theirs.pinepods ?? own.pinepods
        await apply(chosen)
        for station in theirs.radio ?? [] {
            radio.keep(name: station.name, genre: station.genre, url: station.streamURL, kind: station.kind)
        }
    }

    private func apply(_ chosen: SharedSources) async {
        if let source = chosen.jellyfin { await jellyfin.adopt(source) }
        if let source = chosen.calibre, calibre.shared != source {
            try? await calibre.connect(to: source.url, username: source.user, password: source.password)
        }
        if let source = chosen.pinepods, pinepods.shared != source {
            await pinepods.connect(address: source.url, key: source.key, library: podcasts)
        }
    }

    // Sign-ins and keys, so the Keychain.
    private static func stored(_ name: String) -> SharedSources {
        Keychain.read(account: name).flatMap { try? JSONDecoder().decode(SharedSources.self, from: Data($0.utf8)) } ?? SharedSources()
    }

    private static func store(_ sources: SharedSources, _ name: String) {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        Keychain.save(String(decoding: data, as: UTF8.self), account: name)
    }

    /// Pull to refresh: ask every connected source again.
    func refreshSources() async {
        await resolveSources()
        await jellyfin.refresh()
        if !fromDiffuse { await iptv.refresh() }
        await calibre.refresh()
        await pinepods.sync(podcasts)
        await server.refresh()
    }

    func watchSleepTimer() {
        audio.onStopped = { [weak self] in
            if self?.playingVideo == nil { self?.sleep.ignoresProgress = false }
        }
        sleep.onIgnore = { [weak self] on in self?.audio.setIgnoresProgress(on) }
        sleep.onChange = { [weak self] in
            guard let self else { return }
            sleepWait?.cancel()
            sleepWait = Task { await self.enforceSleepTimer() }
        }
    }

    @ObservationIgnored private var sleepWait: Task<Void, Never>?

    private func enforceSleepTimer() async {
        // With video open, "end of episode" is the video's: the player handles it.
        // A live broadcast never ends by itself, so there the timer does the stopping.
        if sleep.mode == .endOfEpisode, let playingVideo, !playingVideo.isLive { return }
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

    static let customPresetLimit = 10
    var customPresets: [SavedPreset] = UserDefaults.standard.data(forKey: "eqCustom")
        .flatMap { try? JSONDecoder().decode([SavedPreset].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(customPresets), forKey: "eqCustom") }
    }

    /// Keeps the bands as they are now; the same name replaces that preset.
    func savePreset(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let saved = SavedPreset(name: name, bands: eqBands)
        if let i = customPresets.firstIndex(where: { $0.name == name }) {
            customPresets[i] = saved
        } else if customPresets.count < Self.customPresetLimit {
            customPresets.append(saved)
        } else {
            return
        }
        eqPresetName = name
    }

    // MARK: New episode alerts

    var alertsNewEpisodes = UserDefaults.standard.bool(forKey: "podcastAlerts") {
        didSet {
            UserDefaults.standard.set(alertsNewEpisodes, forKey: "podcastAlerts")
            if alertsNewEpisodes { EpisodeAlerts.turnOn() }
        }
    }

    func announceNewEpisodes() async {
        await EpisodeAlerts.announce(podcasts.latest(limit: 400), shows: podcasts.shows, enabled: alertsNewEpisodes)
    }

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
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: "profiles")
            if profiles != oldValue { Task { await syncProfiles() } }
        }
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

    @ObservationIgnored private var syncingProfiles = false

    /// Keeps the profiles the same on every device that uses this Diffuse.
    func syncProfiles() async {
        guard !syncingProfiles, let address = server.baseURL?.absoluteString else { return }
        syncingProfiles = true
        defer { syncingProfiles = false }
        let key = "syncedProfiles:" + address
        let last = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Profile].self, from: $0) }
        // Down, open or an older Diffuse: keep what's here and try again later.
        guard let remote = try? await server.profiles() else { return }
        let merged = ProfileSync.merge(local: profiles, remote: remote, last: last)
        if merged != remote, (try? await server.saveProfiles(merged)) == nil { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(merged), forKey: key)
        if merged != profiles {
            profiles = merged
            if !merged.contains(where: { $0.name == profileName }) {
                profileName = merged[0].name
                showsProfilePicker = merged.count > 1
            }
        }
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
        let playlist = liveChannels.first { $0.key == video.channelKey }
        guard server.isConnected,
              let channel = server.lineup.first(where: { $0.serverID == video.liveSession?.channelId && $0.serverID != nil })
                  ?? server.lineup.first(where: { $0.number == playlist?.number && $0.name == playlist?.name }),
              let programme = channel.now, programme.serverID != nil else { return nil }
        return (channel, programme)
    }

    func isFavorite(_ channel: Channel) -> Bool { favorites.contains { $0.key == channel.key } }

    func toggleFavorite(_ channel: Channel) {
        if isFavorite(channel) {
            favorites.removeAll { $0.key == channel.key }
        } else {
            favorites.append(FavoriteChannel(key: channel.key, number: channel.number, name: channel.name, category: channel.category))
        }
    }

    func canRecord(_ video: PlayableVideo) -> Bool { onAir(video) != nil }

    func isRecording(_ video: PlayableVideo) -> Bool {
        guard case let (_, programme)? = onAir(video), let id = programme.serverID else { return false }
        return server.recordingForProgramme(id) != nil
    }

    /// Schedules the programme on now with the server, or cancels it.
    /// The same film or episode in your Jellyfin library.
    private func libraryItem(_ programme: Programme) async -> JellyfinItem? {
        guard jellyfin.isConnected else { return nil }
        func same(_ a: String?, _ b: String) -> Bool { a?.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if let episode = programme.subtitle, !episode.isEmpty {
            let found = (try? await jellyfin.search(episode, type: "Episode")) ?? []
            if let match = found.first(where: { same($0.name, episode) && same($0.seriesName, programme.title) }) { return match }
        }
        let films = (try? await jellyfin.search(programme.title, type: "Movie")) ?? []
        return films.first { same($0.name, programme.title) }
    }

    /// Plays what's on from the beginning. A live stream can't go back past what was kept, so
    /// this looks for it in your library; false when it isn't there.
    func startOver(_ video: PlayableVideo) async -> Bool {
        guard let now = liveChannels.first(where: { $0.key == video.channelKey })?.now,
              let item = await libraryItem(now) else { return false }
        playJellyfin(item, fromStart: true)
        return true
    }

    /// Your own channel, played from the file at the point the schedule has reached.
    private func fromSchedule(_ channel: Channel) async -> PlayableVideo? {
        let time = Date()
        guard channel.fromLibrary,
              let programme = channel.programmes.first(where: { ($0.start ?? .distantFuture) <= time && time < ($0.stop ?? .distantPast) }),
              let start = programme.start, let item = await libraryItem(programme) else { return nil }
        let offset = Date().timeIntervalSince(start)
        // Past the end of the file: the channel is in a break between programmes.
        guard offset < item.runtime - 30, var video = try? await jellyfin.playable(id: item.id, at: offset) else { return nil }
        video.channelKey = channel.key
        video.followsChannel = true
        video.jellyfin = nil // watching a channel doesn't mark things watched
        video.upNext = nil
        video.upNextID = nil
        return video
    }

    func toggleRecording(_ video: PlayableVideo) {
        // As a DVR only, Diffuse's guide isn't loaded until it's needed.
        if server.isConnected && onAir(video) == nil && server.guideLoadedAt == nil {
            Task {
                await server.refreshGuide()
                if server.guideLoadedAt != nil { toggleRecording(video) }
            }
            return
        }
        guard case let (channel, programme)? = onAir(video), let id = programme.serverID else {
            liveError = server.isConnected ? "Diffuse has no guide entry for this channel right now." : "Recording needs a Diffuse server."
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
    var usesServerLiveTV: Bool { fromDiffuse && server.isConnected && !server.lineup.isEmpty }

    /// Diffuse's copy of a channel, which is what it can record.
    func diffuseTwin(_ channel: Channel?) -> Channel? {
        guard let channel, server.isConnected else { return nil }
        if channel.serverID != nil { return channel }
        return server.lineup.first { $0.number == channel.number && $0.name == channel.name }
    }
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
        guard channel.fromLibrary, jellyfin.isConnected else { return watchStream(channel) }
        guard tuningChannel == nil else { return }
        tuningChannel = channel.name
        Task {
            let video = await fromSchedule(channel)
            tuningChannel = nil
            if let video { playingVideo = video } else { watchStream(channel) }
        }
    }

    private func watchStream(_ channel: Channel) {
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
    private(set) var endsAt: Date? { didSet { if endsAt != oldValue { onChange?() } } }
    /// Time left while playback is paused.
    private(set) var held: TimeInterval?
    @ObservationIgnored private var playing = true
    /// Restarts whatever is waiting for the timer.
    @ObservationIgnored var onChange: (() -> Void)?

    func setPlaying(_ now: Bool) {
        playing = now
        if now, let held {
            self.held = nil
            endsAt = Date().addingTimeInterval(held)
        } else if !now, let endsAt {
            held = max(0, endsAt.timeIntervalSinceNow)
            self.endsAt = nil
        }
    }
    /// Goes up each time a timer runs out; the video player pauses when it does.
    private(set) var expirations = 0
    /// Playback carries on, but your place stays where it was when this was turned on.
    var ignoresProgress = false {
        didSet {
            guard ignoresProgress != oldValue else { return }
            if ignoresProgress { cancel() }
            onIgnore?(ignoresProgress)
        }
    }
    @ObservationIgnored var onIgnore: ((Bool) -> Void)?

    var isActive: Bool { mode != nil }

    func start(_ mode: Mode, episodeRemaining: TimeInterval) {
        self.mode = mode
        switch mode {
        case .minutes(let minutes): endsAt = Date().addingTimeInterval(TimeInterval(minutes * 60))
        case .endOfEpisode: endsAt = Date().addingTimeInterval(episodeRemaining)
        }
        ignoresProgress = false
        held = nil
        if !playing { setPlaying(false) }
        onChange?()
    }

    func expire() {
        expirations += 1
        cancel()
    }

    func cancel() {
        mode = nil
        held = nil
        endsAt = nil
        onChange?()
    }

    func remaining(at date: Date) -> TimeInterval {
        if let held { return held }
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
