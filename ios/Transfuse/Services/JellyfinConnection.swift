import Foundation
import Observation

/// The app's link to a Jellyfin server: address and user (UserDefaults), the access token
/// (Keychain), and what the Library and Home screens show. Foundation-only, so ios/Checks tests
/// it on Linux against a real Jellyfin.
@MainActor
@Observable
final class JellyfinConnection {
    enum State: Equatable {
        case notConfigured
        case connecting
        case connected
        /// The token was revoked or expired: sign in again.
        case signedOut
        case offline(String)
    }

    private(set) var state: State = .notConfigured
    private(set) var baseURL: URL?
    private(set) var userName: String?
    private(set) var serverName: String?
    private(set) var version: String?

    private(set) var libraries: [JellyfinItem] = []
    private(set) var continueWatching: [JellyfinItem] = []
    /// Answers of `artwork(show:episode:)`, misses included.
    @ObservationIgnored private var liveArtwork: [String: URL?] = [:]
    private(set) var nextUp: [JellyfinItem] = []
    private(set) var latestMovies: [JellyfinItem] = []
    private(set) var latestEpisodes: [JellyfinItem] = []
    private(set) var movies: [JellyfinItem] = []
    private(set) var shows: [JellyfinItem] = []
    private(set) var albums: [JellyfinItem] = []
    /// My List: favourite movies and shows.
    private(set) var favorites: [JellyfinItem] = []
    private(set) var movieCount = 0
    // Music (refreshMusic): album artists, audio playlists, liked songs, followed artists and
    // albums, and what was played lately.
    private(set) var artists: [JellyfinItem] = []
    private(set) var playlists: [JellyfinItem] = []
    private(set) var favoriteTracks: [JellyfinItem] = []
    private(set) var favoriteMusic: [JellyfinItem] = []
    private(set) var recentTracks: [JellyfinItem] = []
    private(set) var showCount = 0
    /// Unwatched films and shows for Home: ones like what you watched last, then the best rated.
    private(set) var topPicks: [JellyfinItem] = []
    /// Audio started and not finished (audiobooks, long tracks).
    private(set) var listening: [JellyfinItem] = []
    /// The refresh under way and the sign-in it's for, so two callers share one.
    @ObservationIgnored private var refreshing: (key: String, task: Task<Void, Never>)?
    /// Goes up each time Jellyfin has been told a video stopped: pages showing progress reload then.
    private(set) var stopsReported = 0

    /// Streaming limits on Wi-Fi / Ethernet and on cellular or Low Data Mode.
    var wifiQuality: JellyfinQuality = .original {
        didSet { defaults.set(wifiQuality.rawValue, forKey: Key.wifiQuality) }
    }
    var cellularQuality: JellyfinQuality = .mbps4 {
        didSet { defaults.set(cellularQuality.rawValue, forKey: Key.cellularQuality) }
    }
    /// A trial: play MKVs by reading them on this device, rather than having the server convert them.
    var readsMKVs = false {
        didSet { defaults.set(readsMKVs, forKey: Key.readsMKVs) }
    }
    /// Set by the app from the network path (cellular, personal hotspot, Low Data Mode).
    var onExpensiveNetwork = false
    var quality: JellyfinQuality { onExpensiveNetwork ? cellularQuality : wifiQuality }

    private var token: String?
    private var userID: String?
    private let defaults: UserDefaults
    private enum Key {
        static let url = "JellyfinURL", user = "JellyfinUser", userID = "JellyfinUserID", device = "JellyfinDeviceID"
        static let wifiQuality = "JellyfinWiFiQuality", cellularQuality = "JellyfinCellularQuality"
        static let readsMKVs = "JellyfinReadsMKVs"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        wifiQuality = defaults.string(forKey: Key.wifiQuality).flatMap(JellyfinQuality.init) ?? .original
        cellularQuality = defaults.string(forKey: Key.cellularQuality).flatMap(JellyfinQuality.init) ?? .mbps4
        readsMKVs = defaults.bool(forKey: Key.readsMKVs)
        if let saved = defaults.string(forKey: Key.url), let url = URL(string: saved) {
            baseURL = url
            userName = defaults.string(forKey: Key.user)
            userID = defaults.string(forKey: Key.userID)
            token = Keychain.read(account: Self.account(url))
            state = token == nil ? .signedOut : .connecting
        }
    }

    private static func account(_ url: URL) -> String { "jellyfin:" + url.absoluteString }

    /// One id per install; Jellyfin keeps one access token per device id.
    private var deviceID: String {
        if let id = defaults.string(forKey: Key.device) { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: Key.device)
        return id
    }

    var api: JellyfinAPI? {
        baseURL.map {
            var api = JellyfinAPI(baseURL: $0, token: token, userID: userID, deviceID: deviceID, deviceName: DeviceInfo.name)
            api.maxStreamingBitrate = quality.bitrate
            return api
        }
    }

    var isConnected: Bool { state == .connected }

    // MARK: Connecting

    /// Signs in to the Jellyfin at `address` ("media.local", "https://jellyfin.example.com").
    func connect(to address: String, username: String, password: String) async throws {
        guard let url = JellyfinAPI.normalise(address) else {
            throw ServerError(status: 0, message: "Enter the Jellyfin address, like media.local or 192.168.1.20:8096.")
        }
        guard !username.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ServerError(status: 0, message: "Enter your Jellyfin username.")
        }
        let previous = state
        state = .connecting
        var api = JellyfinAPI(baseURL: url, token: nil, userID: nil, deviceID: deviceID, deviceName: DeviceInfo.name)
        do {
            let info = try await api.publicInfo()
            let auth = try await api.authenticate(username: username, password: password)
            api.token = auth.accessToken
            signedIn(url: url, auth: auth, info: info)
            await refresh()
        } catch {
            state = baseURL == nil ? .notConfigured : previous
            throw error
        }
    }

    /// Signs in without switching to that Jellyfin: for a fallback address.
    func signIn(to address: String, username: String, password: String) async throws -> SharedSources.Jellyfin {
        guard let url = JellyfinAPI.normalise(address) else {
            throw ServerError(status: 0, message: "Enter the Jellyfin address, like media.local or 192.168.1.20:8096.")
        }
        let api = JellyfinAPI(baseURL: url, token: nil, userID: nil, deviceID: deviceID, deviceName: DeviceInfo.name)
        let auth = try await api.authenticate(username: username, password: password)
        return .init(url: url.absoluteString, user: auth.user.name, userID: auth.user.id, token: auth.accessToken)
    }

    // MARK: Quick Connect

    /// The pending Quick Connect request (address, secret) while the user approves the code.
    @ObservationIgnored private var quickConnect: (url: URL, secret: String)?

    /// Starts Quick Connect with the Jellyfin at `address`; returns the code to approve in another
    /// signed-in Jellyfin app (Settings › Quick Connect) or in the web dashboard.
    func beginQuickConnect(at address: String) async throws -> String {
        guard let url = JellyfinAPI.normalise(address) else {
            throw ServerError(status: 0, message: "Enter the Jellyfin address, like media.local or 192.168.1.20:8096.")
        }
        let api = JellyfinAPI(baseURL: url, token: nil, userID: nil, deviceID: deviceID, deviceName: DeviceInfo.name)
        guard try await api.quickConnectEnabled() else {
            throw ServerError(status: 403, message: "Quick Connect is turned off on this server (Dashboard › General).")
        }
        let request = try await api.initiateQuickConnect()
        quickConnect = (url, request.secret)
        return request.code
    }

    /// Waits for the code to be approved (polling every `interval`), then signs in.
    func finishQuickConnect(interval: Duration = .seconds(2), timeout: Duration = .seconds(300)) async throws {
        guard let pending = quickConnect else { throw ServerError(status: 0, message: "Start Quick Connect first.") }
        var api = JellyfinAPI(baseURL: pending.url, token: nil, userID: nil, deviceID: deviceID, deviceName: DeviceInfo.name)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while try await !api.quickConnectState(secret: pending.secret).authenticated {
            guard clock.now < deadline else { throw ServerError(status: 408, message: "The Quick Connect code expired. Try again.") }
            try await Task.sleep(for: interval)
        }
        let auth = try await api.authenticate(quickConnectSecret: pending.secret)
        api.token = auth.accessToken
        quickConnect = nil
        let info = try await api.publicInfo()
        signedIn(url: pending.url, auth: auth, info: info)
        await refresh()
    }

    /// Approves another device's Quick Connect code (e.g. a TV) for the signed-in user.
    func approveQuickConnect(code: String) async throws {
        guard let api else { throw ServerError(status: 0, message: "Sign in to Jellyfin first.") }
        try await api.authorizeQuickConnect(code: code.trimmingCharacters(in: .whitespaces))
    }

    private func signedIn(url: URL, auth: JellyfinAuthentication, info: JellyfinPublicInfo) {
        if let old = baseURL, old != url { Keychain.delete(account: Self.account(old)) }
        if baseURL != url || userID != auth.user.id { clearLists() }
        baseURL = url
        token = auth.accessToken
        userID = auth.user.id
        userName = auth.user.name
        serverName = info.serverName
        version = info.version
        defaults.set(url.absoluteString, forKey: Key.url)
        defaults.set(auth.user.name, forKey: Key.user)
        defaults.set(auth.user.id, forKey: Key.userID)
        Keychain.save(auth.accessToken, account: Self.account(url))
    }

    // MARK: Sharing with your other devices

    var shared: SharedSources.Jellyfin? {
        guard let baseURL, let token, let userID else { return nil }
        return .init(url: baseURL.absoluteString, user: userName ?? "", userID: userID, token: token)
    }

    func adopt(_ saved: SharedSources.Jellyfin) async {
        guard shared != saved, let url = URL(string: saved.url) else { return }
        if baseURL != url || userID != saved.userID { clearLists() }
        baseURL = url
        token = saved.token
        userID = saved.userID
        userName = saved.user
        defaults.set(saved.url, forKey: Key.url)
        defaults.set(saved.user, forKey: Key.user)
        defaults.set(saved.userID, forKey: Key.userID)
        Keychain.save(saved.token, account: Self.account(url))
        state = .connecting
        await refresh()
    }

    // MARK: My List & watched

    func isFavorite(_ item: JellyfinItem) -> Bool {
        if removedFavorites.contains(item.id) { return false }
        return (favorites + favoriteTracks + favoriteMusic).contains { $0.id == item.id } || (item.userData?.isFavorite ?? false)
    }

    /// Favourites removed this session (item copies elsewhere still say isFavorite).
    private var removedFavorites: Set<String> = []

    func toggleFavorite(_ item: JellyfinItem) async throws {
        guard let api else { return }
        let favorite = !isFavorite(item)
        try await api.setFavorite(item.id, favorite)
        if favorite {
            removedFavorites.remove(item.id)
            var copy = item
            copy.userData = copy.userData ?? JellyfinItem.UserData()
            copy.userData?.isFavorite = true
            // Liked songs and followed artists stay out of the film My List.
            switch item.type {
            case "Movie", "Series": favorites.append(copy)
            case "Audio": favoriteTracks.append(copy)
            default: favoriteMusic.append(copy)
            }
        } else {
            removedFavorites.insert(item.id)
            favorites.removeAll { $0.id == item.id }
            favoriteTracks.removeAll { $0.id == item.id }
            favoriteMusic.removeAll { $0.id == item.id }
        }
    }

    func setPlayed(_ item: JellyfinItem, _ played: Bool) async throws {
        guard let api else { return }
        try await api.setPlayed(item.id, played)
        continueWatching = (try? await api.resume(limit: 16)) ?? continueWatching
        nextUp = (try? await api.nextUp(limit: 16)) ?? nextUp
    }

    func disconnect(signOut: Bool = true) async {
        if signOut, let api, token != nil { try? await api.logout() }
        if let baseURL { Keychain.delete(account: Self.account(baseURL)) }
        for key in [Key.url, Key.user, Key.userID] { defaults.removeObject(forKey: key) }
        baseURL = nil
        token = nil
        userID = nil
        userName = nil
        serverName = nil
        version = nil
        clearLists()
        state = .notConfigured
    }

    /// Reloads what Home and Library show. Each part appears as soon as it arrives, and a call
    /// made while one is already running for this sign-in waits for that one.
    func refresh() async {
        guard let api, token != nil else { return }
        let key = sessionKey
        if let refreshing, refreshing.key == key { return await refreshing.task.value }
        let task = Task { await reload(api, key) }
        refreshing = (key, task)
        await task.value
        if refreshing?.task == task { refreshing = nil }
    }

    /// Who the lists belong to.
    private var sessionKey: String { "\(baseURL?.absoluteString ?? "")|\(userID ?? "")|\(token ?? "")" }

    private func reload(_ api: JellyfinAPI, _ key: String) async {
        // Every request runs to completion: cancelling a URLSession task deadlocks on Linux Foundation.
        let info = load(key, { try await api.publicInfo() }) {
            self.serverName = $0.serverName
            self.version = $0.version
            self.state = .connected
        }
        let required = [
            load(key, { try await api.views() }) { self.libraries = $0 },
            load(key, { try await api.resume(limit: 16) }) { self.continueWatching = $0 },
            load(key, { try await api.nextUp(limit: 16) }) { self.nextUp = $0 },
            load(key, { try await api.latest(limit: 24) }) {
                self.latestMovies = $0.filter { $0.type == "Movie" }
                self.latestEpisodes = $0.filter { $0.type == "Episode" || $0.type == "Series" }
            },
            load(key, { try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], sortBy: ["SortName"], limit: 120)) }) {
                self.movies = $0.items
                self.movieCount = $0.totalRecordCount ?? $0.items.count
            },
            load(key, { try await api.items(JellyfinQuery(includeItemTypes: ["Series"], sortBy: ["SortName"], limit: 120)) }) {
                self.shows = $0.items
                self.showCount = $0.totalRecordCount ?? $0.items.count
            },
            load(key, {
                try await api.items(JellyfinQuery(includeItemTypes: ["MusicAlbum"], sortBy: ["DateCreated"], sortOrder: "Descending", limit: 1000))
            }) { self.albums = $0.items },
        ]
        // Home can do without these: a failure leaves what was there.
        let extras = [
            load(key, {
                try await api.items(JellyfinQuery(includeItemTypes: ["Movie", "Series"], sortBy: ["SortName"], limit: 500, isFavorite: true))
            }) { self.favorites = $0.items },
            load(key, { try await api.resume(limit: 16, mediaTypes: ["Audio"]) }) { self.listening = $0 },
            load(key, { try await Self.picks(api) }) { self.topPicks = $0 },
        ]

        var failures: [Error] = []
        for task in [info] + required {
            if let error = await task.value { failures.append(error) }
        }
        for task in extras { _ = await task.value }
        // Signed out or switched to someone else meanwhile.
        guard key == sessionKey else { return }
        if failures.contains(where: { ($0 as? ServerError)?.status == 401 }) {
            token = nil
            if let baseURL { Keychain.delete(account: Self.account(baseURL)) }
            clearLists()
            state = .signedOut
        } else if let error = failures.first {
            state = .offline(error.localizedDescription)
        } else {
            state = .connected
        }
    }

    /// One request, put on screen as soon as it answers.
    private func load<T: Sendable>(_ key: String, _ fetch: @escaping @Sendable () async throws -> T,
                                   into apply: @escaping @MainActor (T) -> Void) -> Task<Error?, Never> {
        Task {
            do {
                let value = try await fetch()
                if key == sessionKey { apply(value) }
                return nil
            } catch {
                return error
            }
        }
    }

    private nonisolated static func picks(_ api: JellyfinAPI) async throws -> [JellyfinItem] {
        let types = ["Movie", "Series"]
        let last = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], sortBy: ["DatePlayed"],
                                                     sortOrder: "Descending", limit: 1, isPlayed: true)).items.first
        var picks: [JellyfinItem] = []
        if let last { picks = try await api.similar(itemID: last.id, limit: 12).filter { !$0.isPlayed } }
        let rated = try await api.items(JellyfinQuery(includeItemTypes: types, sortBy: ["CommunityRating"],
                                                      sortOrder: "Descending", limit: 24, isPlayed: false)).items
        picks += rated.filter { item in !picks.contains { $0.id == item.id } }
        return Array(picks.prefix(24))
    }

    private func clearLists() {
        libraries = []
        continueWatching = []
        nextUp = []
        latestMovies = []
        latestEpisodes = []
        movies = []
        shows = []
        albums = []
        favorites = []
        artists = []
        playlists = []
        favoriteTracks = []
        favoriteMusic = []
        recentTracks = []
        topPicks = []
        listening = []
        movieCount = 0
        showCount = 0
    }

    // MARK: Browsing

    /// Every film and show, or only those with one of `ratings`: all of them, not just a first page.
    func titles(rated ratings: [String]) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: ["Movie", "Series"], officialRatings: ratings)).items
    }

    /// A series' episodes in order (season, episode).
    func episodes(of series: JellyfinItem) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(parentID: series.id, includeItemTypes: ["Episode"],
                                                 sortBy: ["ParentIndexNumber", "IndexNumber", "SortName"])).items
    }

    /// What a series' Play button starts: the episode to resume, else the first unwatched one.
    /// Specials (season 0, which sorts first) only when there's nothing else, or one is half watched.
    nonisolated static func episodeToPlay(_ episodes: [JellyfinItem]) -> JellyfinItem? {
        let regular = episodes.filter { $0.parentIndexNumber != 0 }
        let pool = regular.isEmpty ? episodes : regular
        return episodes.first { $0.resumePosition > 0 && !$0.isPlayed } ?? pool.first { !$0.isPlayed } ?? pool.first
    }

    func tracks(of album: JellyfinItem) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(parentID: album.id, includeItemTypes: ["Audio"],
                                                 sortBy: ["ParentIndexNumber", "IndexNumber", "SortName"])).items
    }

    func search(_ term: String) async throws -> [JellyfinItem] {
        guard let api, !term.isEmpty else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: ["Movie", "Series", "Episode", "MusicAlbum", "Audio"],
                                                 limit: 40, searchTerm: term)).items
    }

    func search(_ term: String, type: String) async throws -> [JellyfinItem] {
        guard let api, !term.isEmpty else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: [type], limit: 25, searchTerm: term)).items
    }

    func actors(_ term: String) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.named("/Persons", term)
    }

    func artists(_ term: String) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.named("/Artists", term)
    }

    /// What an actor is in.
    func appearances(personID: String) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: ["Movie", "Series", "Episode"], personIDs: [personID])).items
    }

    // MARK: Display helpers

    func details(_ item: JellyfinItem) async throws -> JellyfinItem {
        guard let api else { return item }
        return try await api.details(itemID: item.id)
    }

    func similar(to item: JellyfinItem) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.similar(itemID: item.id)
    }

    /// One page of a browse grid.
    func browse(_ query: JellyfinQuery) async throws -> JellyfinItems {
        guard let api else { return JellyfinItems(items: [], totalRecordCount: 0) }
        return try await api.items(query)
    }

    func genres(of type: String) async throws -> [String] {
        guard let api else { return [] }
        return try await api.genres(includeItemTypes: [type])
    }

    func personImageURL(_ person: JellyfinPerson) -> URL? { api?.personImageURL(person) }
    func posterURL(_ item: JellyfinItem) -> URL? { api?.posterURL(item) }

    // MARK: Music

    /// Loads the Audio tab's Jellyfin shelves. Sequential on purpose (see `refresh`).
    func refreshMusic() async {
        guard let api, token != nil else { return }
        if let page = try? await api.albumArtists() { artists = page }
        if let page = try? await api.items(JellyfinQuery(includeItemTypes: ["Playlist"], sortBy: ["SortName"])) {
            playlists = page.items.filter { $0.mediaType == "Audio" }
        }
        if let page = try? await api.items(JellyfinQuery(includeItemTypes: ["Audio"], sortBy: ["SortName"], limit: 500, isFavorite: true)) {
            favoriteTracks = page.items
        }
        if let page = try? await api.items(JellyfinQuery(includeItemTypes: ["MusicArtist", "MusicAlbum"], sortBy: ["SortName"], isFavorite: true)) {
            favoriteMusic = page.items
        }
        if let page = try? await api.items(JellyfinQuery(includeItemTypes: ["Audio"], sortBy: ["DatePlayed"], sortOrder: "Descending",
                                                         limit: 30, isPlayed: true)) {
            recentTracks = page.items
        }
    }

    /// An artist's albums, newest first.
    func albums(by artist: JellyfinItem) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: ["MusicAlbum"], sortBy: ["ProductionYear", "SortName"],
                                                 sortOrder: "Descending", albumArtistIDs: [artist.id])).items
    }

    /// The artist's most played songs (alphabetical when nothing has been played yet).
    func topSongs(by artist: JellyfinItem, limit: Int = 10) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: ["Audio"], sortBy: ["PlayCount", "SortName"], sortOrder: "Descending",
                                                 limit: limit, artistIDs: [artist.id])).items
    }

    /// Every song, shuffled by the server.
    func shuffledSongs(limit: Int = 150) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.items(JellyfinQuery(includeItemTypes: ["Audio"], sortBy: ["Random"], limit: limit)).items
    }

    func instantMix(from item: JellyfinItem) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.instantMix(from: item.id)
    }

    func lyrics(forTrackID id: String) async throws -> JellyfinLyrics? {
        guard let api else { return nil }
        return try await api.lyrics(itemID: id)
    }

    func artist(withID id: String) async throws -> JellyfinItem? {
        if let known = artists.first(where: { $0.id == id }) { return known }
        guard let api else { return nil }
        return try await api.item(id)
    }

    func playlistItems(_ playlist: JellyfinItem) async throws -> [JellyfinItem] {
        guard let api else { return [] }
        return try await api.playlistItems(playlist.id)
    }

    @discardableResult
    func createPlaylist(named name: String, with items: [JellyfinItem] = []) async throws -> String? {
        guard let api else { return nil }
        let id = try await api.createPlaylist(name: name, itemIDs: items.map(\.id))
        await refreshPlaylists()
        return id
    }

    /// Adds songs the playlist doesn't have yet. Jellyfin gives repeated songs one shared entry
    /// id, so duplicates couldn't be removed one at a time.
    @discardableResult
    func add(_ items: [JellyfinItem], to playlist: JellyfinItem) async throws -> Int {
        guard let api else { return 0 }
        let present = Set(try await api.playlistItems(playlist.id).map(\.id))
        var seen = present
        let new = items.filter { seen.insert($0.id).inserted }
        guard !new.isEmpty else { return 0 }
        try await api.addToPlaylist(playlist.id, itemIDs: new.map(\.id))
        await refreshPlaylists()
        return new.count
    }

    /// Removes entries (items from `playlistItems`, which carry their entry id).
    func remove(_ entries: [JellyfinItem], from playlist: JellyfinItem) async throws {
        guard let api else { return }
        try await api.removeFromPlaylist(playlist.id, entryIDs: entries.compactMap(\.playlistItemId))
        await refreshPlaylists()
    }

    func delete(playlist: JellyfinItem) async throws {
        guard let api else { return }
        try await api.deleteItem(playlist.id)
        playlists.removeAll { $0.id == playlist.id }
    }

    private func refreshPlaylists() async {
        guard let api else { return }
        if let page = try? await api.items(JellyfinQuery(includeItemTypes: ["Playlist"], sortBy: ["SortName"])) {
            playlists = page.items.filter { $0.mediaType == "Audio" }
        }
    }
    func backdropURL(_ item: JellyfinItem) -> URL? { api?.backdropURL(item) }

    /// "2025 · 1h 58m" / "S2 E5 · 30m".
    static func meta(_ item: JellyfinItem) -> String {
        let length: String? = item.runtime > 0 ? Self.duration(item.runtime) : nil
        if let episode = item.episodeLabel { return [episode, length].compactMap { $0 }.joined(separator: " · ") }
        return [item.productionYear.map(String.init), length].compactMap { $0 }.joined(separator: " · ")
    }

    /// "1h 58m", "44m", "40s".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? "\(h)h \(String(format: "%02d", m))m" : "\(m)m"
    }

    /// "6:12", "1:02:03": a position on the timeline.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds), 0)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The design's poster card model.
    func movie(_ item: JellyfinItem) -> Movie {
        Movie(title: item.name, year: item.productionYear ?? 0, runtime: item.runtime > 0 ? Self.duration(item.runtime) : "",
              formats: [], synopsis: item.overview ?? "", artwork: posterURL(item), backdrop: backdropURL(item), jellyfinID: item.id)
    }

    /// The design's Continue Watching card model.
    func continueItem(_ item: JellyfinItem) -> ContinueItem {
        let title = item.seriesName ?? item.name
        let subtitle: String
        if item.type == "Episode" {
            subtitle = [item.episodeLabel, item.name].compactMap { $0 }.joined(separator: " · ")
        } else if item.runtime > 0 {
            subtitle = "\(Self.duration(max(item.runtime - item.resumePosition, 0))) left"
        } else {
            subtitle = Self.meta(item)
        }
        return ContinueItem(title: title, subtitle: subtitle, progress: item.progress, artwork: api?.backdropURL(item, maxWidth: 700), jellyfinID: item.id)
    }

    /// The design's album card model.
    func album(_ item: JellyfinItem) -> Album {
        Album(title: item.name, artist: item.albumArtist ?? item.artists?.first ?? "", hue: Self.hue(item.name),
              artwork: posterURL(item), jellyfinID: item.id)
    }

    /// The audio player's track model.
    func track(_ item: JellyfinItem) -> Track {
        Track(title: item.name, artist: item.albumArtist ?? item.artists?.first ?? "", album: item.album ?? "",
              duration: item.runtime, artwork: posterURL(item), jellyfinID: item.id)
    }

    /// A stable artwork tint for items without images.
    static func hue(_ name: String) -> Double {
        var hash: UInt32 = 5381
        for scalar in name.unicodeScalars { hash = (hash &* 33) &+ scalar.value }
        return Double(hash % 360)
    }

    func item(withID id: String) -> JellyfinItem? {
        (continueWatching + nextUp + latestMovies + latestEpisodes + movies + shows + albums + topPicks + listening).first { $0.id == id }
    }

    // MARK: Playback

    /// Resolves a stream and resumes where the user left off (unless `fromStart`). `unwrapping`: read an MKV
    /// on this device when that's turned on and possible. The player can only go back to the server if it knows the stream.
    func playable(_ item: JellyfinItem, fromStart: Bool = false, at: TimeInterval? = nil, unwrapping: Bool = true) async throws -> PlayableVideo {
        guard let api else { throw ServerError(status: 0, message: "Not signed in to Jellyfin.") }
        let stream = try await api.stream(for: item)
        // Segments and the next episode are optional extras: failures don't block playback.
        let runtime = max(item.runtime, 1)
        let reads = unwrapping && readsMKVs
        async let unwrapped = reads ? onDevice(stream, runtime: item.runtime) : nil
        let skips = ((try? await api.mediaSegments(itemID: item.id)) ?? []).compactMap { Self.skip($0, runtime: runtime) }
        let upNext = item.type == "Episode" ? (try? await api.nextEpisode(after: item)) ?? nil : nil
        let details = try? await api.playbackDetails(itemID: item.id)
        let trickplay = details.flatMap { api.trickplay($0, mediaSourceID: stream.mediaSourceID) }
        let chapters = (details?.chapters ?? []).enumerated().map { index, chapter in
            Chapter(title: chapter.name ?? "Chapter \(index + 1)", time: Self.clock(chapter.start),
                    fraction: min(chapter.start / runtime, 1),
                    artwork: api.chapterImageURL(itemID: item.id, index: index, tag: chapter.imageTag))
        }
        let subtitle: String
        if item.type == "Episode" {
            subtitle = [item.seriesName, item.episodeLabel].compactMap { $0 }.joined(separator: " · ")
        } else {
            subtitle = Self.meta(item)
        }
        // The server's current position, not the one in a list loaded earlier.
        let latest = details?.userData != nil ? details! : item
        let resume = at ?? (fromStart || latest.isPlayed ? 0 : latest.resumePosition)
        let playing = await unwrapped ?? stream
        return PlayableVideo(title: item.name, subtitle: subtitle, duration: runtime, position: resume,
                             chapterMarks: chapters.map(\.fraction).filter { $0 > 0 }, chapters: chapters, trickplay: trickplay,
                             upNext: upNext.map { [$0.episodeLabel, $0.name].compactMap { $0 }.joined(separator: " · ") },
                             upNextID: upNext?.id, upNextArtwork: upNext.flatMap { api.posterURL($0) },
                             segments: skips, url: playing.url, jellyfin: playing, identity: item.identity)
    }

    /// The same stream read from the MKV on this device, without the server converting anything. nil when
    /// the file won't have it, or takes too long to open: then the server does it, as always.
    private func onDevice(_ stream: JellyfinStream, runtime: TimeInterval) async -> JellyfinStream? {
        guard let file = stream.file else { return nil }
        // The file's own tracks, in its order.
        let audio = stream.audioTracks.filter { $0.isExternal != true }.map(\.index).sorted()
        let subtitles = stream.subtitleTracks.filter { $0.isExternal != true }.map(\.index).sorted()
        let sound = stream.audioIndex.flatMap { audio.firstIndex(of: $0) }
        let opened = await withTaskGroup(of: MKVStream?.self) { group in
            group.addTask { try? await MKVStream(HTTPSource(url: file), sound: sound, duration: runtime > 0 ? runtime : nil) }
            group.addTask {
                try? await Task.sleep(for: .seconds(8))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let opened, opened.soundPlaces.allSatisfy(audio.indices.contains), opened.subtitlePlaces.allSatisfy(subtitles.indices.contains)
        else { return nil }
        var own = stream
        own.onDevice = .init(audio: opened.soundPlaces.map { audio[$0] }, subtitles: opened.subtitlePlaces.map { subtitles[$0] })
        // Subtitles kept beside the file, or made of pictures, still need the server.
        if let wanted = stream.subtitleTrack, !own.switchesLocally(subtitle: wanted) { return nil }
        guard let url = try? MKVServer.shared.open(opened) else { return nil }
        own.url = url
        own.method = .directPlay
        return own
    }

    /// Jellyfin segment types onto the design's Smart Skip kinds (fractions of the runtime).
    static func skip(_ segment: JellyfinSegment, runtime: TimeInterval) -> SkipSegment? {
        let kind: SkipSegment.Kind
        switch segment.type {
        case "Intro", "Recap": kind = .intro
        case "Outro", "Preview": kind = .outro
        case "Commercial": kind = .commercial
        default: return nil
        }
        guard segment.end > segment.start else { return nil }
        return SkipSegment(kind: kind, start: min(segment.start / runtime, 1), end: min(segment.end / runtime, 1))
    }

    /// An item by id, playing from `time`.
    func playable(id: String, at time: TimeInterval) async throws -> PlayableVideo {
        guard let api else { throw ServerError(status: 0, message: "Not signed in to Jellyfin.") }
        return try await playable(api.item(id), at: time)
    }

    /// A picture for something on Live TV, from the library: the episode's own if its title
    /// matches, else the show's or film's.
    func artwork(show: String, episode: String?) async -> URL? {
        guard let api, token != nil else { return nil }
        let key = show + "|" + (episode ?? "")
        if let known = liveArtwork[key] { return known }
        func same(_ a: String, _ b: String) -> Bool {
            a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        do {
            var url: URL?
            if let episode, !episode.isEmpty {
                let found = try await search(episode, type: "Episode")
                if let match = found.first(where: { same($0.name, episode) && same($0.seriesName ?? "", show) }) {
                    url = api.posterURL(match, maxWidth: 500)
                }
            }
            if url == nil {
                let found = try await search(show, type: "Series") + search(show, type: "Movie")
                if let match = found.first(where: { same($0.name, show) }) { url = api.backdropURL(match, maxWidth: 700) }
            }
            liveArtwork[key] = .some(url)
            return url
        } catch {
            return nil
        }
    }

    /// The next episode, ready to play (Up Next).
    func playableNext(_ id: String) async throws -> PlayableVideo {
        guard let api else { throw ServerError(status: 0, message: "Not signed in to Jellyfin.") }
        return try await playable(api.item(id), fromStart: true)
    }

    /// Switches tracks by asking Jellyfin for a new stream. The old play session is stopped
    /// so the server ends its conversion; the caller starts reporting the new one.
    func restream(_ stream: JellyfinStream, audioIndex: Int?, subtitleIndex: Int?, position: TimeInterval) async throws -> JellyfinStream {
        guard let api else { throw ServerError(status: 0, message: "Not signed in to Jellyfin.") }
        let next = try await api.stream(stream, audioIndex: audioIndex, subtitleIndex: subtitleIndex)
        try? await api.reportStopped(stream, position: position)
        return next
    }

    func reportStart(_ stream: JellyfinStream, position: TimeInterval) async {
        try? await api?.reportStart(stream, position: position)
    }

    func reportProgress(_ stream: JellyfinStream, position: TimeInterval, paused: Bool) async {
        try? await api?.reportProgress(stream, position: position, paused: paused)
    }

    /// The same for a place saved while offline. False when it didn't get there.
    func sendPlace(_ stream: JellyfinStream, position: TimeInterval) async -> Bool {
        guard let api else { return false }
        do { try await api.reportStopped(stream, position: position) } catch { return false }
        stopsReported += 1
        continueWatching = (try? await api.resume(limit: 16)) ?? continueWatching
        nextUp = (try? await api.nextUp(limit: 16)) ?? nextUp
        return true
    }

    /// Saves the resume point, then refreshes Continue Watching.
    func reportStopped(_ stream: JellyfinStream, position: TimeInterval) async {
        try? await api?.reportStopped(stream, position: position)
        stopsReported += 1
        guard let api else { return }
        continueWatching = (try? await api.resume(limit: 16)) ?? continueWatching
        nextUp = (try? await api.nextUp(limit: 16)) ?? nextUp
    }
}
