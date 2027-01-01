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
    var playingVideo: PlayableVideo? { didSet { videoChanged() } }

    /// Off unless chosen: music, radio or a podcast picks up again once video is closed.
    var resumesAudioAfterVideo = UserDefaults.standard.bool(forKey: "resumeAudioAfterVideo") {
        didSet { UserDefaults.standard.set(resumesAudioAfterVideo, forKey: "resumeAudioAfterVideo") }
    }
    @ObservationIgnored private var videoOpen = false
    /// The sleep timer's count when video opened, if audio was playing then.
    @ObservationIgnored private var audioToResume: Int?

    /// Audio never plays over video: the player or Multiview opening pauses it.
    private func videoChanged() {
        if playingVideo != nil || showsMultiview {
            if !videoOpen {
                videoOpen = true
                audioToResume = audio.isPlaying ? sleep.expirations : nil
            }
            audio.heldForVideo = true
            if audio.isPlaying { audio.pause() }
        } else if videoOpen {
            // The player and Multiview hand over to each other: give the other one a moment.
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                guard videoOpen, playingVideo == nil, !showsMultiview else { return }
                videoOpen = false
                audio.heldForVideo = false
                // Not when the sleep timer is what ended the video.
                if resumesAudioAfterVideo && audioToResume == sleep.expirations && !audio.isPlaying { audio.play() }
                audioToResume = nil
            }
        }
    }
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

    /// Connects each kind of source: Diffuse's, or your fallback addresses while it's down.
    /// Never both. Asked again whenever Diffuse comes or goes.
    func resolveSources() async {
        await syncProfiles()
        // One at a time, and finished even if whoever asked stops waiting.
        let previous = resolving
        let next = Task {
            await previous?.value
            await decideSources()
        }
        resolving = next
        await next.value
    }

    @ObservationIgnored private var resolving: Task<Void, Never>?

    private func decideSources() async {
        // Still waiting for Diffuse's password: decide once it's in.
        guard server.state != .needsPassword else { return }
        // Nothing to decide until there's an address, or you've said there won't be one.
        guard server.baseURL != nil || chosenMode == DiffuseMode.off.rawValue else { return }
        // Once running, only "everything" changes, and only when Diffuse comes or goes.
        if resolvedSources, diffuseMode != .provider || server.isConnected == fromDiffuse { return }
        let last = Self.stored("diffuseSources")
        var own = Self.stored("ownSources")
        // Whatever is connected and didn't come from Diffuse is yours. While Diffuse is the
        // source nothing connected is, so what was saved stays as it is.
        if !UserDefaults.standard.bool(forKey: "diffuseOnly") {
            func mine<T: Equatable>(_ current: T?, _ theirs: T?, _ kept: T?) -> T? {
                current == nil ? nil : current == theirs ? kept : current
            }
            own.jellyfin = mine(jellyfin.shared, last.jellyfin, own.jellyfin)
            own.calibre = mine(calibre.shared, last.calibre, own.calibre)
            own.pinepods = mine(pinepods.shared, last.pinepods, own.pinepods)
            Self.store(own, "ownSources")
        }
        fallbacks = own
        if !resolvedSources {
            let hasOwn = own.jellyfin != nil || own.calibre != nil || own.pinepods != nil || iptv.isConfigured
            diffuseMode = DiffuseMode.initial(saved: chosenMode, hasOwnSources: hasOwn)
            server.dvrOnly = diffuseMode != .provider
        }
        var theirs: SharedSources?
        if diffuseMode == .provider { theirs = try? await server.sources() }
        // Already using your own, and Diffuse still isn't answering.
        if resolvedSources, theirs == nil, !fromDiffuse { return }
        resolvedSources = true
        fromDiffuse = theirs != nil
        UserDefaults.standard.set(fromDiffuse, forKey: "diffuseOnly")
        guard let theirs else {
            // Let go of what Diffuse was providing that you have no address of your own for.
            // Its sign-ins aren't yours to sign out.
            if own.jellyfin == nil, last.jellyfin != nil, jellyfin.shared == last.jellyfin { await jellyfin.disconnect(signOut: false) }
            if own.calibre == nil, last.calibre != nil, calibre.shared == last.calibre { calibre.disconnect() }
            if own.pinepods == nil, last.pinepods != nil, pinepods.shared == last.pinepods { pinepods.disconnect(podcasts) }
            return await apply(own)
        }
        Self.store(theirs, "diffuseSources")
        // Only Diffuse's. Your own stay saved for when it's down, so don't sign out of them.
        if theirs.jellyfin == nil, jellyfin.shared != nil { await jellyfin.disconnect(signOut: false) }
        if theirs.calibre == nil, calibre.shared != nil { calibre.disconnect() }
        if theirs.pinepods == nil, pinepods.shared != nil { pinepods.disconnect(podcasts) }
        await apply(theirs)
        for station in theirs.radio ?? [] {
            radio.keep(name: station.name, genre: station.genre, url: station.streamURL, kind: station.kind)
        }
    }

    /// Your own addresses, used while Diffuse is down.
    private(set) var fallbacks = SharedSources()

    /// Saves a fallback address. It's put to use at once if Diffuse is down now.
    func saveFallbacks(_ change: (inout SharedSources) -> Void) async {
        var own = Self.stored("ownSources")
        change(&own)
        Self.store(own, "ownSources")
        fallbacks = own
        guard diffuseMode == .provider, !fromDiffuse else { return }
        if own.jellyfin == nil, jellyfin.shared != nil { await jellyfin.disconnect(signOut: false) }
        if own.calibre == nil, calibre.shared != nil { calibre.disconnect() }
        if own.pinepods == nil, pinepods.shared != nil { pinepods.disconnect(podcasts) }
        await apply(own)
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
                guard !videoOpen else { return } // a video was opened while it tuned
                let host = station.streamURL.host ?? ""
                let track = Track(title: station.name, artist: station.genre.isEmpty ? host : station.genre, album: "Radio",
                                  duration: 0, artwork: radio.artworkURL(station))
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

    /// Picks an audiobook or long track back up where it was left.
    func resumeJellyfinAudio(_ item: JellyfinItem) {
        var entry = AudioPlayer.Item(track: jellyfin.track(item), source: .jellyfin(item))
        entry.startAt = item.resumePosition
        audio.play([entry])
        showsAudioPlayer = true
    }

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
                guard !videoOpen else { return }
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
                let songs = try await jellyfin.shuffledSongs()
                guard !videoOpen else { return }
                playJellyfinTracks(songs)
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
    var showsMultiview = false { didSet { videoChanged() } }
    var showsRemote = false
    /// The muted preview in the guide and on Program Info.
    let livePreview = LivePreview()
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
    /// Kids profiles see only children's ratings, and no live TV.
    var kidsLimits = UserDefaults.standard.object(forKey: "kidsLimits") as? Bool ?? true {
        didSet { UserDefaults.standard.set(kidsLimits, forKey: "kidsLimits") }
    }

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

    /// Films and episodes kept on this device.
    let downloads = Downloader()

    /// Push notifications from the Diffuse server.
    let push = PushNotifications.shared

    /// A tapped notification: a finished recording plays; otherwise Live TV opens (DVR).
    func openNotification(_ opened: PushNotifications.Opened) {
        push.opened = nil
        // A tap mustn't get past kids mode, or past a PIN that hasn't been entered yet.
        if isKidsMode || (showsProfilePicker && activeProfile.hasPIN) { return }
        if opened.event == "finished", let recording = server.recording(opened.recordingID) {
            play(recording)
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
        for profile in merged where !profile.hasPIN { ProfilePINs.delete(profile.key) }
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
              !profiles.enumerated().contains(where: { $0.offset != index && isTaken(new.name, by: $0.element) })
        else { return false }
        if new.name != old.name { new.serverName = old.serverName ?? old.name }
        let wasActive = old.name == profileName
        profiles[index] = new
        if wasActive { profileName = new.name }
        return true
    }

    /// A renamed profile still owns its old name: its recordings and PIN are filed under it.
    func isTaken(_ name: String, by profile: Profile) -> Bool {
        profile.name.caseInsensitiveCompare(name) == .orderedSame || profile.key == name.lowercased()
    }

    var adults: [Profile] { profiles.filter { !$0.isKid } }

    /// Whether `profile` is the only adult left, who has to stay one.
    func isLastAdult(_ profile: Profile) -> Bool { !profile.isKid && adults.count == 1 }

    func delete(_ profile: Profile) {
        guard profiles.count > 1, !isLastAdult(profile) else { return }
        profiles.removeAll { $0.id == profile.id }
        ProfilePINs.delete(profile.key)
        if profile.name == profileName { profileName = profiles[0].name }
        // So a new profile of the same name doesn't inherit the PIN, where Diffuse allows it.
        if profile.hasPIN {
            Task { try? await server.removePIN(current: "", profile: profile.key) }
        }
    }

    // MARK: Switching and PINs

    /// What has to be passed before switching to `profile`; nil when nothing does.
    /// `adultVerified`: an adult's PIN was just entered to get this far.
    func lock(on profile: Profile, adultVerified: Bool = false, then done: @escaping @MainActor () -> Void) -> PINRequest? {
        if profile.hasPIN { return PINRequest(kind: .enter, profiles: [profile], done: done) }
        if isKidsMode && !profile.isKid && !adultVerified { return adultLock(then: done) }
        // Going into kids mode: make sure there's a way of holding it.
        if profile.isKid && !isKidsMode && !adults.contains(where: \.hasPIN) { return adultLock(then: done) }
        return nil
    }

    /// An adult's PIN, or choosing one when no adult has any. nil when there is no adult at all.
    func adultLock(then done: @escaping @MainActor () -> Void) -> PINRequest? {
        guard !adults.isEmpty else { return nil }
        let locked = adults.filter(\.hasPIN)
        if !locked.isEmpty {
            return PINRequest(kind: .enter, profiles: locked, reason: "An adult's PIN is needed.", done: done)
        }
        let adult = activeProfile.isKid ? adults[0] : activeProfile
        return PINRequest(kind: .create, profiles: [adult],
                          reason: "Kids mode needs an adult's PIN, so it can't be left without one.", done: done)
    }

    /// Switches, once anything in the way has been passed.
    func use(_ profile: Profile) {
        profileName = profile.name
        showsProfilePicker = false
        // Settings stays up over the app: kids don't get it.
        if profile.isKid { showsSettings = false }
    }

    /// The PIN is Diffuse's to keep. A Diffuse without that (an older one, or one with no
    /// password) leaves it to this device.
    private func cannotKeepPINs(_ error: Error) -> Bool {
        if error is DecodingError { return true }
        guard let error = error as? ServerError else { return false }
        return [403, 404, 405].contains(error.status) && error.message != "wrong PIN"
    }

    private func pinFailure(_ error: Error) -> PINResult {
        switch (error as? ServerError)?.status {
        case 403: .wrong
        case 429: .locked
        default: .unreachable
        }
    }

    private func setHasPIN(_ on: Bool, for profile: Profile) {
        if let index = profiles.firstIndex(where: { $0.key == profile.key }), profiles[index].hasPIN != on {
            profiles[index].hasPIN = on
        }
    }

    func checkPIN(_ pin: String, for profile: Profile) async -> PINResult {
        let key = profile.key
        guard server.baseURL != nil else { return ProfilePINs.check(pin, for: key) }
        do {
            switch try await server.checkPIN(pin, profile: key).result {
            case "ok":
                ProfilePINs.save(pin, for: key)
                return .ok
            case "wrong": return .wrong
            case "locked": return .locked
            default:
                // A PIN made on this device before Diffuse knew about it: hand it over.
                let local = ProfilePINs.check(pin, for: key)
                if local == .ok { try? await server.setPIN(pin, current: "", profile: key) }
                return local
            }
        } catch {
            let local = ProfilePINs.check(pin, for: key)
            return cannotKeepPINs(error) || local != .unset ? local : .unreachable
        }
    }

    func createPIN(_ pin: String, for profile: Profile) async -> PINResult {
        let key = profile.key
        if server.baseURL != nil {
            do {
                switch try await server.checkPIN(pin, profile: key).result {
                case "unset": try await server.setPIN(pin, current: "", profile: key)
                case "ok": break
                case "locked": setHasPIN(true, for: profile); return .locked
                default: setHasPIN(true, for: profile); return .wrong
                }
            } catch {
                if !cannotKeepPINs(error) { return pinFailure(error) }
            }
        }
        ProfilePINs.save(pin, for: key)
        setHasPIN(true, for: profile)
        return .ok
    }

    /// `current` has already been checked.
    func changePIN(_ pin: String, current: String, for profile: Profile) async -> PINResult {
        if server.baseURL != nil {
            do { try await server.setPIN(pin, current: current, profile: profile.key) }
            catch { if !cannotKeepPINs(error) { return pinFailure(error) } }
        }
        ProfilePINs.save(pin, for: profile.key)
        setHasPIN(true, for: profile)
        return .ok
    }

    func removePIN(current: String, for profile: Profile) async -> PINResult {
        if server.baseURL != nil {
            do { try await server.removePIN(current: current, profile: profile.key) }
            catch { if !cannotKeepPINs(error) { return pinFailure(error) } }
        }
        ProfilePINs.delete(profile.key)
        setHasPIN(false, for: profile)
        return .ok
    }

    func play(_ video: PlayableVideo) { playingVideo = video }

    func recordingPlace(_ id: String) -> TimeInterval {
        RecordingPlaces.position(id, profile: activeProfile.key, name: profileName)
    }

    /// Plays a DVR recording from where you stopped, or from the beginning.
    func play(_ recording: ServerRecording, fromStart: Bool = false) {
        guard var video = server.playable(recording) else { return }
        video.identity = tvdb.match(title: recording.title, airDate: recording.start)?.identity
        video.recordingID = recording.id
        // A recording still in progress opens at its live end unless told where to go.
        let place = fromStart ? 0 : recordingPlace(recording.id)
        video.position = video.isGrowing ? max(place, 0.1) : place
        playingVideo = video
    }

    // MARK: Recording what's on

    /// The title and line under it for a video. Live TV reads them from the guide as it is now,
    /// not as it was when the channel was tuned.
    func showing(_ video: PlayableVideo) -> (title: String, subtitle: String) {
        guard video.isLive, !video.followsChannel, let channel = liveChannels.first(where: { $0.key == video.channelKey }),
              let now = channel.now, now.title != "No guide information"
        else { return (video.title, video.subtitle) }
        return (now.title, [channel.number, channel.name, now.time].filter { !$0.isEmpty }.joined(separator: " · "))
    }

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

    /// The channel the guide is showing, for warming its neighbours.
    var highlightedChannel: String?

    /// Time Warp to a time before what was kept, out of the provider's archive. False when the
    /// channel has none there, or it couldn't be had (`liveError` says why).
    @discardableResult
    func timeWarp(_ channel: Channel, title: String, from start: Date) async -> Bool {
        guard let twin = diffuseTwin(channel), twin.catchupDays > 0,
              start > Date.now.addingTimeInterval(-Double(twin.catchupDays) * 86400),
              start < Date.now.addingTimeInterval(-60) else { return false }
        do {
            var video: PlayableVideo
            do {
                video = try await server.watchCatchup(twin, title: title, from: start)
            } catch let error as ServerError where error.status == 409 && playingVideo?.liveSession != nil {
                // Every tuner is taken, one of them by what's being left: let it go first.
                let left = playingVideo
                if let session = left?.liveSession { await server.leave(session) }
                do {
                    video = try await server.watchCatchup(twin, title: title, from: start)
                } catch {
                    // Still no: back to the channel.
                    if let old = liveChannels.first(where: { $0.key == left?.channelKey }) { watchLive(old) }
                    throw error
                }
            }
            video.channelKey = channel.key
            playingVideo = video
            return true
        } catch {
            liveError = "Couldn't Time Warp to \(title). \(error.localizedDescription)"
            return false
        }
    }

    /// Time Warp to the programme's start. A live stream can't go back past what was kept, so
    /// this plays it from your library, or failing that the provider's archive, remembering the
    /// channel; false when neither has it.
    func startOver(_ video: PlayableVideo) async -> Bool {
        guard let channel = liveChannels.first(where: { $0.key == video.channelKey }), let now = channel.now else { return false }
        guard let item = await libraryItem(now),
              var file = try? await jellyfin.playable(item, fromStart: true) else {
            guard let start = now.start, now.title != "No guide information" else { return false }
            return await timeWarp(channel, title: now.title, from: start)
        }
        file.channelKey = channel.key
        file.followsChannel = true
        file.jellyfin = nil // watching a channel doesn't mark things watched
        file.upNext = nil
        file.upNextID = nil
        playingVideo = file
        return true
    }

    /// Back to the channel a Time Warp came from.
    func jumpBack(_ video: PlayableVideo) {
        if let channel = liveChannels.first(where: { $0.key == video.channelKey }) { watchLive(channel) }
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

    /// Plays a download, with or without a server in reach.
    func playDownload(_ record: DownloadRecord, fromStart: Bool = false) {
        guard record.state == .done, let url = downloads.url(record) else { return }
        playingVideo = PlayableVideo(
            title: record.title, subtitle: record.subtitle, duration: record.runtime,
            position: fromStart ? 0 : record.resumePosition, url: url, downloadID: record.id,
            savedSubtitles: record.subtitles.map { SavedSubtitle(label: $0.label, file: downloads.file($0.file), isDefault: $0.isDefault) })
    }

    /// Plays a Jellyfin movie or episode, resuming where it was left (unless `fromStart`).
    /// A downloaded copy is used when there is one.
    func playJellyfin(_ item: JellyfinItem, fromStart: Bool = false) {
        if let record = downloads.record(for: item.id, profile: activeProfile.key, isKid: isKidsMode),
           record.state == .done, downloads.url(record) != nil {
            return playDownload(record, fromStart: fromStart)
        }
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
            // The player takes the preview's stream, if it is this one.
            _ = livePreview.handOver(channel)
            let now = channel.now
            playingVideo = PlayableVideo(
                title: now?.title ?? channel.name,
                subtitle: [channel.number, channel.name, now?.time ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                isLive: true, duration: 1, position: 0, programmeStart: ServerConnection.clock(.now), url: url, channelKey: channel.key)
            return
        }
        guard channel.serverID != nil else { return }
        guard tuningChannel == nil else { return }
        // Already on screen, muted: the player carries on with that stream.
        if playingVideo == nil, let video = livePreview.handOver(channel) {
            playingVideo = video
            return
        }
        tuningChannel = channel.name
        Task {
            defer { tuningChannel = nil }
            do {
                var video: PlayableVideo
                do {
                    video = try await server.watchLive(channel)
                } catch let error as ServerError where error.status == 409 && playingVideo?.liveSession != nil {
                    // Every tuner is taken, one of them by the channel being left: let it go first.
                    let left = playingVideo
                    if let session = left?.liveSession { await server.leave(session) }
                    do {
                        video = try await server.watchLive(channel)
                    } catch {
                        // Still no: go back to where we were.
                        if let old = liveChannels.first(where: { $0.key == left?.channelKey }),
                           var back = try? await server.watchLive(old) {
                            back.channelKey = old.key
                            playingVideo = back
                        }
                        throw error
                    }
                }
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
