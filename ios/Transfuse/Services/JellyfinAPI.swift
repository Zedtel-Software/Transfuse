import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // Linux (ios/Checks); part of Foundation on Apple platforms
#endif

// Client for a Jellyfin server (checked against Jellyfin 12.1's OpenAPI and a live server).
// Requests carry `Authorization: MediaBrowser Client=…, Device=…, DeviceId=…, Version=…, Token=…`
// (the legacy X-Emby-* headers and api_key are removed in Jellyfin 12). URLs handed to AVPlayer,
// which can't send headers, use the `ApiKey` query parameter instead — never both on one request.

// MARK: - Models (Jellyfin's PascalCase JSON → camelCase via JSONDecoder.jellyfin)

struct JellyfinPublicInfo: Decodable, Sendable {
    var serverName: String
    var version: String
    var id: String
    var startupWizardCompleted: Bool?
}

struct JellyfinUser: Decodable, Hashable, Sendable {
    var id: String
    var name: String
    var serverId: String?
}

struct JellyfinAuthentication: Decodable, Sendable {
    var user: JellyfinUser
    var accessToken: String
    var serverId: String
}

struct JellyfinItem: Decodable, Identifiable, Hashable, Sendable {
    struct UserData: Decodable, Hashable, Sendable {
        var playbackPositionTicks: Int64?
        var playedPercentage: Double?
        var played: Bool?
        var isFavorite: Bool?
        var unplayedItemCount: Int?
        var lastPlayedDate: String?
    }

    /// `ImageTags` as a struct: dictionary keys would go through the key strategy too.
    struct ImageTags: Decodable, Hashable, Sendable {
        var primary: String?
        var thumb: String?
        var logo: String?
        var banner: String?
    }

    struct NameID: Decodable, Hashable, Sendable {
        var name: String
        var id: String
    }

    var id: String
    var name: String
    /// Movie, Series, Season, Episode, MusicAlbum, Audio, AudioBook, Book, CollectionFolder…
    var type: String
    var collectionType: String?
    var mediaType: String?
    var overview: String?
    var productionYear: Int?
    var premiereDate: Date?
    var dateCreated: Date?
    var runTimeTicks: Int64?
    var officialRating: String?
    var communityRating: Double?
    var genres: [String]?
    /// Only with `fields=Chapters` / `fields=Trickplay` (see `playbackDetails(itemID:)`).
    var chapters: [JellyfinChapter]?
    /// Playlist contents only: this entry's id, for removing it.
    var playlistItemId: String?
    /// Media source ID → width → thumbnails.
    var trickplay: [String: [String: JellyfinTrickplayInfo]]?
    /// Only with `details(itemID:)`.
    var people: [JellyfinPerson]?
    var taglines: [String]?
    var studios: [NameID]?
    var criticRating: Double?
    var remoteTrailers: [JellyfinTrailer]?
    var childCount: Int?
    var indexNumber: Int?
    var parentIndexNumber: Int?
    var seriesId: String?
    var seriesName: String?
    var seasonId: String?
    var album: String?
    var albumId: String?
    var albumArtist: String?
    var albumArtists: [NameID]?
    var artists: [String]?
    var artistItems: [NameID]?
    var imageTags: ImageTags?
    var backdropImageTags: [String]?
    var parentBackdropItemId: String?
    var parentBackdropImageTags: [String]?
    var seriesPrimaryImageTag: String?
    var albumPrimaryImageTag: String?
    var userData: UserData?
    /// IMDb / TMDb / TheTVDB ids (for Trakt and OpenSubtitles).
    var providerIds: ProviderIDs?

    struct ProviderIDs: Decodable, Hashable, Sendable {
        var imdb: String?
        var tmdb: String?
        var tvdb: String?
    }

    /// Length in seconds.
    var runtime: TimeInterval { Double(runTimeTicks ?? 0) / 10_000_000 }
    /// Where to resume, in seconds (0 when unplayed or finished).
    var resumePosition: TimeInterval { Double(userData?.playbackPositionTicks ?? 0) / 10_000_000 }
    var progress: Double { (userData?.playedPercentage ?? 0) / 100 }
    var isPlayed: Bool { userData?.played ?? false }

    /// What this is, for Trakt and OpenSubtitles.
    var identity: MediaIdentity {
        MediaIdentity(isEpisode: type == "Episode", title: type == "Episode" ? (seriesName ?? name) : name, episodeTitle: type == "Episode" ? name : nil,
                      year: productionYear, imdb: providerIds?.imdb, tmdb: providerIds?.tmdb.flatMap(Int.init), tvdb: providerIds?.tvdb.flatMap(Int.init),
                      season: parentIndexNumber, episode: indexNumber)
    }

    /// "S2 E5".
    var episodeLabel: String? {
        guard type == "Episode" else { return nil }
        switch (parentIndexNumber, indexNumber) {
        case let (season?, episode?): return "S\(season) E\(episode)"
        case let (nil, episode?): return "E\(episode)"
        default: return nil
        }
    }
}

struct JellyfinSegmentPage: Decodable, Sendable {
    var items: [JellyfinSegment]
}

struct JellyfinItems: Decodable, Sendable {
    var items: [JellyfinItem]
    var totalRecordCount: Int?
}

struct JellyfinMediaSource: Decodable, Hashable, Sendable {
    var id: String
    var container: String?
    var supportsDirectPlay: Bool
    var supportsDirectStream: Bool
    var supportsTranscoding: Bool?
    /// Relative URL (with ApiKey) when the server has to convert the file for this device.
    var transcodingUrl: String?
    var runTimeTicks: Int64?
    var bitrate: Int?
    var mediaStreams: [JellyfinMediaStream]?
    var defaultAudioStreamIndex: Int?
    var defaultSubtitleStreamIndex: Int?
}

/// One video, audio or subtitle stream of a media source (`Index` is what PlaybackInfo takes).
struct JellyfinMediaStream: Decodable, Hashable, Sendable {
    var type: String
    var index: Int
    var language: String?
    var displayTitle: String?
    var title: String?
    var codec: String?
    var isDefault: Bool?
    var isForced: Bool?
    var isExternal: Bool?
    var isTextSubtitleStream: Bool?
    /// Subtitles: Hls (a rendition in the master playlist), Encode (burned in), External, Embed.
    var deliveryMethod: String?

    var name: String { displayTitle ?? title ?? language ?? "Track \(index)" }
}

struct JellyfinPlaybackInfo: Decodable, Sendable {
    var mediaSources: [JellyfinMediaSource]
    var playSessionId: String?
}

/// Timed (LRC) or plain lyrics from GET /Audio/{id}/Lyrics.
struct JellyfinLyrics: Decodable, Hashable, Sendable {
    struct Line: Decodable, Hashable, Sendable {
        var text: String
        /// Ticks; nil for unsynced lyrics.
        var start: Int64?

        var time: TimeInterval? { start.map { Double($0) / 10_000_000 } }
    }
    var lyrics: [Line]

    var isSynced: Bool { !lyrics.isEmpty && lyrics.allSatisfy { $0.start != nil } }
}

/// Cast and crew (`type`: Actor, Director, Writer, Producer, GuestStar…).
struct JellyfinPerson: Decodable, Hashable, Sendable {
    var name: String
    var id: String
    var role: String?
    var type: String?
    var primaryImageTag: String?
}

struct JellyfinTrailer: Decodable, Hashable, Sendable {
    var url: String
    var name: String?
}

/// One trickplay resolution: `tileWidth` × `tileHeight` thumbnails per sheet, `interval` in ms.
struct JellyfinTrickplayInfo: Decodable, Hashable, Sendable {
    var width: Int
    var height: Int
    var tileWidth: Int
    var tileHeight: Int
    var thumbnailCount: Int
    var interval: Int
}

struct JellyfinChapter: Decodable, Hashable, Sendable {
    var startPositionTicks: Int64
    var name: String?
    var imageTag: String?

    var start: TimeInterval { Double(startPositionTicks) / 10_000_000 }
}

/// A media segment (Jellyfin 10.10+, filled by plugins such as Intro Skipper): drives Smart Skip.
struct JellyfinSegment: Decodable, Hashable, Sendable {
    /// Unknown, Commercial, Preview, Recap, Outro, Intro.
    var type: String
    var startTicks: Int64
    var endTicks: Int64

    var start: TimeInterval { Double(startTicks) / 10_000_000 }
    var end: TimeInterval { Double(endTicks) / 10_000_000 }
}

/// Quick Connect: sign in by approving a code from a device that is already signed in.
struct JellyfinQuickConnect: Decodable, Hashable, Sendable {
    var authenticated: Bool
    var secret: String
    var code: String
}

/// How a stream reaches the player, for Jellyfin's playback reports.
enum JellyfinPlayMethod: String, Codable, Hashable, Sendable {
    case directPlay = "DirectPlay", directStream = "DirectStream", transcode = "Transcode"
}

/// Where a download comes from.
struct JellyfinDownloadPlan: Sendable {
    struct Subtitle: Sendable {
        var label: String
        var url: URL
        var isDefault: Bool
    }
    var url: URL
    var isHLS: Bool
    var mediaSourceID: String
    var subtitles: [Subtitle]
}

/// A resolved stream plus what the playback reports need.
struct JellyfinStream: Hashable, Sendable {
    var url: URL
    var itemID: String
    var mediaSourceID: String
    var playSessionID: String?
    var method: JellyfinPlayMethod
    var audioTracks: [JellyfinMediaStream] = []
    var subtitleTracks: [JellyfinMediaStream] = []
    /// The tracks this stream plays (subtitle nil = off).
    var audioIndex: Int?
    var subtitleIndex: Int?
    /// The MKV itself, when its video and sound could play here and only the wrapping is in the way.
    var file: URL?
    /// Set when this device unwraps the file, instead of the server: the tracks it offers, by `index`,
    /// in the stream's order.
    var onDevice: OnDevice?

    struct OnDevice: Hashable, Sendable {
        var audio: [Int]
        var subtitles: [Int]
    }

    var audioTrack: JellyfinMediaStream? { audioTracks.first { $0.index == audioIndex } }
    var subtitleTrack: JellyfinMediaStream? { subtitleTracks.first { $0.index == subtitleIndex } }

    /// Whether AVPlayer can switch to `subtitle` itself: a text track already offered as an HLS
    /// rendition of a server-converted stream, or read from the file on this device. Anything else needs
    /// a new stream from Jellyfin.
    func switchesLocally(subtitle: JellyfinMediaStream) -> Bool {
        if let onDevice { return onDevice.subtitles.contains(subtitle.index) }
        return method == .transcode && subtitle.deliveryMethod == "Hls"
    }
}

/// The most a stream may use. Above it Jellyfin converts the video down instead of sending
/// the file as is.
enum JellyfinQuality: String, CaseIterable, Identifiable, Sendable {
    case original, mbps20, mbps8, mbps4, mbps1_5, kbps720
    var id: String { rawValue }

    var bitrate: Int {
        switch self {
        case .original: 120_000_000
        case .mbps20: 20_000_000
        case .mbps8: 8_000_000
        case .mbps4: 4_000_000
        case .mbps1_5: 1_500_000
        case .kbps720: 720_000
        }
    }

    var label: String {
        switch self {
        case .original: "Original"
        case .mbps20: "20 Mbps · 4K"
        case .mbps8: "8 Mbps · 1080p"
        case .mbps4: "4 Mbps · 720p"
        case .mbps1_5: "1.5 Mbps · 480p"
        case .kbps720: "720 kbps · Data Saver"
        }
    }
}

/// GET /Items filters (Jellyfin's query names).
struct JellyfinQuery: Sendable {
    var parentID: String? = nil
    var includeItemTypes: [String] = []
    var recursive = true
    var sortBy: [String] = ["SortName"]
    var sortOrder = "Ascending"
    var limit: Int? = nil
    var startIndex: Int? = nil
    var searchTerm: String? = nil
    var isFavorite: Bool? = nil
    /// false = unwatched only.
    var isPlayed: Bool? = nil
    var genres: [String] = []
    var officialRatings: [String] = []
    var artistIDs: [String] = []
    var albumArtistIDs: [String] = []
    var personIDs: [String] = []
    var filters: [String] = []
    var fields: [String] = JellyfinAPI.defaultFields

    var queryItems: [URLQueryItem] {
        var q: [URLQueryItem] = [URLQueryItem(name: "recursive", value: recursive ? "true" : "false"),
                                 URLQueryItem(name: "sortBy", value: sortBy.joined(separator: ",")),
                                 URLQueryItem(name: "sortOrder", value: sortOrder),
                                 URLQueryItem(name: "fields", value: fields.joined(separator: ",")),
                                 URLQueryItem(name: "enableTotalRecordCount", value: "true")]
        if let parentID { q.append(URLQueryItem(name: "parentId", value: parentID)) }
        if !includeItemTypes.isEmpty { q.append(URLQueryItem(name: "includeItemTypes", value: includeItemTypes.joined(separator: ","))) }
        if let limit { q.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let startIndex { q.append(URLQueryItem(name: "startIndex", value: String(startIndex))) }
        if let searchTerm, !searchTerm.isEmpty { q.append(URLQueryItem(name: "searchTerm", value: searchTerm)) }
        if let isFavorite { q.append(URLQueryItem(name: "isFavorite", value: isFavorite ? "true" : "false")) }
        if let isPlayed { q.append(URLQueryItem(name: "isPlayed", value: isPlayed ? "true" : "false")) }
        if !genres.isEmpty { q.append(URLQueryItem(name: "genres", value: genres.joined(separator: "|"))) }
        if !officialRatings.isEmpty { q.append(URLQueryItem(name: "officialRatings", value: officialRatings.joined(separator: "|"))) }
        if !artistIDs.isEmpty { q.append(URLQueryItem(name: "artistIds", value: artistIDs.joined(separator: ","))) }
        if !albumArtistIDs.isEmpty { q.append(URLQueryItem(name: "albumArtistIds", value: albumArtistIDs.joined(separator: ","))) }
        if !personIDs.isEmpty { q.append(URLQueryItem(name: "personIds", value: personIDs.joined(separator: ","))) }
        if !filters.isEmpty { q.append(URLQueryItem(name: "filters", value: filters.joined(separator: ","))) }
        return q
    }
}

extension JSONDecoder {
    /// Jellyfin's PascalCase keys ("RunTimeTicks") to Swift's camelCase ("runTimeTicks").
    static let jellyfin: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            let key = path.last!.stringValue
            return JellyfinKey(stringValue: key.prefix(1).lowercased() + key.dropFirst())
        }
        decoder.dateDecodingStrategy = JSONDecoder.transfuse.dateDecodingStrategy
        return decoder
    }()
}

private struct JellyfinKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

// MARK: - Client

struct JellyfinAPI: Sendable {
    var baseURL: URL
    var token: String?
    var userID: String?
    /// Stable per install and user: Jellyfin keeps one access token per device id.
    var deviceID: String
    var deviceName: String
    var clientVersion = "0.1.0"
    var session: URLSession = TransfuseAPI.cookieless
    /// Streaming limit (bits per second) sent with PlaybackInfo.
    var maxStreamingBitrate = JellyfinQuality.original.bitrate

    static let defaultFields = ["Overview", "Genres", "DateCreated", "ChildCount", "PrimaryImageAspectRatio", "ParentId", "ProviderIds"]

    /// "media.local" → "http://media.local:8096". Keeps an explicit scheme, port and path (reverse proxies).
    static func normalise(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.scheme == "http" || parts.scheme == "https" else { return nil }
        if parts.port == nil && parts.scheme == "http" && (parts.path.isEmpty || parts.path == "/") { parts.port = 8096 }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        // People paste the web UI address ("…/web/#/home.html").
        if parts.path.hasSuffix("/web") { parts.path.removeLast(4) }
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// The `MediaBrowser` authorization value; values are quoted and URL-encoded.
    var authorization: String {
        func value(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~ "))) ?? s }
        var parts = ["Client=\"Transfuse\"", "Device=\"\(value(deviceName))\"", "DeviceId=\"\(value(deviceID))\"", "Version=\"\(value(clientVersion))\""]
        if let token { parts.append("Token=\"\(value(token))\"") }
        return "MediaBrowser " + parts.joined(separator: ", ")
    }

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let relative = URLComponents(string: path)
        parts.path += relative?.path ?? path
        let items = (relative?.queryItems ?? []) + query
        parts.queryItems = items.isEmpty ? nil : items
        return parts.url!
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url(path, query: query))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        // Through Diffuse, the token here is Diffuse's.
        if let url = request.url { try await HomeCheck.shared.allow(url) }
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            throw ServerError(status: 0, message: error.localizedDescription)
        }
        let (data, response) = result
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let message: String
            switch status {
            case 401: message = "Jellyfin didn't accept the username or password."
            case 403: message = "This Jellyfin account isn't allowed to do that."
            default: message = text.isEmpty ? "Jellyfin answered \(status)." : text
            }
            throw ServerError(status: status, message: message)
        }
        return data
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try JSONDecoder.jellyfin.decode(T.self, from: await send(request("GET", path, query: query)))
    }

    private func post(_ path: String, query: [URLQueryItem] = [], json: [String: Any]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try await send(request("POST", path, query: query, body: body))
    }

    private var userQuery: [URLQueryItem] { userID.map { [URLQueryItem(name: "userId", value: $0)] } ?? [] }

    // MARK: Server & sign-in

    func publicInfo() async throws -> JellyfinPublicInfo { try await get("/System/Info/Public") }

    func authenticate(username: String, password: String) async throws -> JellyfinAuthentication {
        let data = try await post("/Users/AuthenticateByName", json: ["Username": username, "Pw": password])
        return try JSONDecoder.jellyfin.decode(JellyfinAuthentication.self, from: data)
    }

    func quickConnectEnabled() async throws -> Bool {
        try JSONDecoder.jellyfin.decode(Bool.self, from: await send(request("GET", "/QuickConnect/Enabled")))
    }

    /// Starts a Quick Connect request; show `code` and poll `quickConnectState`.
    func initiateQuickConnect() async throws -> JellyfinQuickConnect {
        try JSONDecoder.jellyfin.decode(JellyfinQuickConnect.self, from: await send(request("POST", "/QuickConnect/Initiate")))
    }

    func quickConnectState(secret: String) async throws -> JellyfinQuickConnect {
        try await get("/QuickConnect/Connect", query: [URLQueryItem(name: "secret", value: secret)])
    }

    /// Exchanges an approved Quick Connect request for an access token.
    func authenticate(quickConnectSecret secret: String) async throws -> JellyfinAuthentication {
        let data = try await post("/Users/AuthenticateWithQuickConnect", json: ["Secret": secret])
        return try JSONDecoder.jellyfin.decode(JellyfinAuthentication.self, from: data)
    }

    /// Approves another device's Quick Connect code for this user (e.g. signing in a TV).
    func authorizeQuickConnect(code: String) async throws {
        var query = [URLQueryItem(name: "code", value: code)]
        if let userID { query.append(URLQueryItem(name: "userId", value: userID)) }
        _ = try await send(request("POST", "/QuickConnect/Authorize", query: query))
    }

    /// Ends this device's session on the server.
    func logout() async throws { _ = try await send(request("POST", "/Sessions/Logout")) }

    // MARK: Browsing

    /// The user's libraries (Movies, Shows, Music…).
    func views() async throws -> [JellyfinItem] {
        let result: JellyfinItems = try await get("/UserViews", query: userQuery)
        return result.items
    }

    func items(_ query: JellyfinQuery) async throws -> JellyfinItems {
        try await get("/Items", query: userQuery + query.queryItems)
    }

    func item(_ id: String) async throws -> JellyfinItem {
        try await get("/Items/\(id)", query: userQuery + [URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ","))])
    }

    /// The item with what a detail page shows: cast and crew, studios, taglines, trailers.
    func details(itemID: String) async throws -> JellyfinItem {
        let fields = Self.defaultFields + ["People", "Studios", "Taglines", "RemoteTrailers"]
        return try await get("/Items/\(itemID)", query: userQuery + [URLQueryItem(name: "fields", value: fields.joined(separator: ","))])
    }

    /// Actors or music artists matching a search (`/Persons`, `/Artists`).
    func named(_ path: String, _ term: String, extra: [URLQueryItem] = []) async throws -> [JellyfinItem] {
        let page: JellyfinItems = try await get(path, query: userQuery + extra + [
            URLQueryItem(name: "searchTerm", value: term), URLQueryItem(name: "limit", value: "20"),
        ])
        return page.items
    }

    /// Genre names used by items of these types, for browse filters.
    func genres(includeItemTypes: [String]) async throws -> [String] {
        let page: JellyfinItems = try await get("/Genres", query: userQuery + [
            URLQueryItem(name: "includeItemTypes", value: includeItemTypes.joined(separator: ",")),
            URLQueryItem(name: "sortBy", value: "SortName"),
        ])
        return page.items.map(\.name)
    }

    // MARK: Music

    /// Artists with albums of their own (not every featured artist).
    func albumArtists(limit: Int = 1000) async throws -> [JellyfinItem] {
        let page: JellyfinItems = try await get("/Artists/AlbumArtists", query: userQuery + [
            URLQueryItem(name: "sortBy", value: "SortName"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        return page.items
    }

    /// A station seeded from a song, album, artist or playlist.
    func instantMix(from itemID: String, limit: Int = 50) async throws -> [JellyfinItem] {
        let page: JellyfinItems = try await get("/Items/\(itemID)/InstantMix", query: userQuery + [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        return page.items
    }

    /// Lyrics, or nil when the song has none (Jellyfin answers 404).
    func lyrics(itemID: String) async throws -> JellyfinLyrics? {
        do {
            return try await get("/Audio/\(itemID)/Lyrics")
        } catch let error as ServerError where error.status == 404 {
            return nil
        }
    }

    func playlistItems(_ playlistID: String) async throws -> [JellyfinItem] {
        let page: JellyfinItems = try await get("/Playlists/\(playlistID)/Items", query: userQuery + [
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        return page.items
    }

    /// Creates an audio playlist and returns its id.
    func createPlaylist(name: String, itemIDs: [String]) async throws -> String {
        struct Created: Decodable { var id: String }
        var body: [String: Any] = ["Name": name, "Ids": itemIDs, "MediaType": "Audio"]
        if let userID { body["UserId"] = userID }
        let data = try await post("/Playlists", json: body)
        return try JSONDecoder.jellyfin.decode(Created.self, from: data).id
    }

    func addToPlaylist(_ playlistID: String, itemIDs: [String]) async throws {
        _ = try await send(request("POST", "/Playlists/\(playlistID)/Items",
                                   query: userQuery + [URLQueryItem(name: "ids", value: itemIDs.joined(separator: ","))]))
    }

    /// Removes entries by `playlistItemId` (one song can be in a playlist twice).
    func removeFromPlaylist(_ playlistID: String, entryIDs: [String]) async throws {
        _ = try await send(request("DELETE", "/Playlists/\(playlistID)/Items",
                                   query: [URLQueryItem(name: "entryIds", value: entryIDs.joined(separator: ","))]))
    }

    func deleteItem(_ itemID: String) async throws {
        _ = try await send(request("DELETE", "/Items/\(itemID)"))
    }

    /// "More Like This".
    func similar(itemID: String, limit: Int = 12) async throws -> [JellyfinItem] {
        let page: JellyfinItems = try await get("/Items/\(itemID)/Similar", query: userQuery + [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        return page.items
    }

    /// The item with its chapters and trickplay manifest.
    func playbackDetails(itemID: String) async throws -> JellyfinItem {
        try await get("/Items/\(itemID)", query: userQuery + [URLQueryItem(name: "fields", value: "Chapters,Trickplay")])
    }

    func chapters(itemID: String) async throws -> [JellyfinChapter] {
        try await playbackDetails(itemID: itemID).chapters ?? []
    }

    /// Continue Watching (videos with a resume point) or, with `mediaTypes: ["Audio"]`, listening.
    func resume(limit: Int = 20, mediaTypes: [String] = ["Video"]) async throws -> [JellyfinItem] {
        let result: JellyfinItems = try await get("/UserItems/Resume", query: userQuery + [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "mediaTypes", value: mediaTypes.joined(separator: ",")),
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        return result.items
    }

    /// The next unwatched episode of each series in progress.
    func nextUp(limit: Int = 20) async throws -> [JellyfinItem] {
        let result: JellyfinItems = try await get("/Shows/NextUp", query: userQuery + [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        return result.items
    }

    /// Recently added in a library (an array, unlike /Items).
    func latest(parentID: String? = nil, limit: Int = 16) async throws -> [JellyfinItem] {
        var query = userQuery + [URLQueryItem(name: "limit", value: String(limit)),
                                 URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ","))]
        if let parentID { query.append(URLQueryItem(name: "parentId", value: parentID)) }
        return try await get("/Items/Latest", query: query)
    }

    /// The episode after `episode` in its series, if any.
    func nextEpisode(after episode: JellyfinItem) async throws -> JellyfinItem? {
        guard let series = episode.seriesId else { return nil }
        let page: JellyfinItems = try await get("/Shows/\(series)/Episodes", query: userQuery + [
            URLQueryItem(name: "adjacentTo", value: episode.id),
            URLQueryItem(name: "fields", value: Self.defaultFields.joined(separator: ",")),
        ])
        guard let index = page.items.firstIndex(where: { $0.id == episode.id }), index + 1 < page.items.count else { return nil }
        return page.items[index + 1]
    }

    func setFavorite(_ itemID: String, _ favorite: Bool) async throws {
        _ = try await send(request(favorite ? "POST" : "DELETE", "/UserFavoriteItems/\(itemID)", query: userQuery))
    }

    // MARK: Playback

    /// Intro / recap / outro / commercial ranges (empty without a segment provider plugin).
    func mediaSegments(itemID: String) async throws -> [JellyfinSegment] {
        let page: JellyfinSegmentPage = try await get("/MediaSegments/\(itemID)")
        return page.items
    }

    /// What iOS plays natively: everything else is converted to HLS by the server, as is any
    /// file over `maxBitrate`.
    static func deviceProfile(maxBitrate: Int = JellyfinQuality.original.bitrate) -> [String: Any] { [
        "Name": "Transfuse iOS",
        "MaxStreamingBitrate": maxBitrate,
        "MaxStaticBitrate": maxBitrate,
        "DirectPlayProfiles": [
            ["Container": "mp4,m4v,mov", "Type": "Video", "VideoCodec": "h264,hevc", "AudioCodec": "aac,mp3,ac3,eac3,alac,flac"],
            ["Container": "mp3,aac,m4a,m4b,flac,alac,wav", "Type": "Audio"],
        ],
        // Fragmented MP4: Apple's HLS plays no HEVC from .ts segments.
        "TranscodingProfiles": [
            ["Container": "mp4", "Type": "Video", "VideoCodec": "h264,hevc", "AudioCodec": "aac,ac3,eac3", "Protocol": "hls",
             "Context": "Streaming", "MinSegments": 2, "BreakOnNonKeyFrames": true],
            ["Container": "aac", "Type": "Audio", "AudioCodec": "aac", "Protocol": "hls", "Context": "Streaming"],
        ],
        "SubtitleProfiles": [["Format": "vtt", "Method": "Hls"], ["Format": "vtt", "Method": "External"]],
    ] }

    /// Track indices only apply together with `mediaSourceID` (Jellyfin ignores them otherwise);
    /// subtitle -1 turns subtitles off.
    func playbackInfo(itemID: String, mediaSourceID: String? = nil, audioIndex: Int? = nil, subtitleIndex: Int? = nil,
                      allowDirect: Bool = true) async throws -> JellyfinPlaybackInfo {
        var body: [String: Any] = ["DeviceProfile": Self.deviceProfile(maxBitrate: maxStreamingBitrate),
                                   "MaxStreamingBitrate": maxStreamingBitrate]
        if let mediaSourceID { body["MediaSourceId"] = mediaSourceID }
        if let audioIndex { body["AudioStreamIndex"] = audioIndex }
        if let subtitleIndex { body["SubtitleStreamIndex"] = subtitleIndex }
        if !allowDirect {
            body["EnableDirectPlay"] = false
            body["EnableDirectStream"] = false
        }
        let data = try await post("/Items/\(itemID)/PlaybackInfo", query: userQuery, json: body)
        return try JSONDecoder.jellyfin.decode(JellyfinPlaybackInfo.self, from: data)
    }

    /// Picks direct play when iOS can play the file, otherwise the server's HLS conversion.
    func stream(for item: JellyfinItem) async throws -> JellyfinStream {
        let info = try await playbackInfo(itemID: item.id)
        return try stream(item.id, isAudio: item.mediaType == "Audio" || item.type == "Audio", name: item.name, info: info)
    }

    /// A new stream of the same item with other tracks. Direct play can't add subtitles or pick
    /// another audio track on the server's side, so this always asks for the converted stream
    /// (the video is copied, not re-encoded, when iOS can play it).
    func stream(_ current: JellyfinStream, audioIndex: Int?, subtitleIndex: Int?) async throws -> JellyfinStream {
        let info = try await playbackInfo(itemID: current.itemID, mediaSourceID: current.mediaSourceID,
                                          audioIndex: audioIndex, subtitleIndex: subtitleIndex ?? -1, allowDirect: false)
        return try stream(current.itemID, isAudio: false, name: "this video", info: info)
    }

    /// What to fetch for watching offline: the file itself when iOS plays it as it is, otherwise
    /// the server's HLS conversion, plus every text subtitle. Pictures-as-subtitles are left out.
    func downloadPlan(itemID: String) async throws -> JellyfinDownloadPlan {
        let info = try await playbackInfo(itemID: itemID)
        guard let source = info.mediaSources.first else {
            throw ServerError(status: 404, message: "Jellyfin has no file to download.")
        }
        let target: URL
        let isHLS = !source.supportsDirectPlay
        if isHLS {
            let converted = try await playbackInfo(itemID: itemID, mediaSourceID: source.id, subtitleIndex: -1, allowDirect: false)
            guard let path = converted.mediaSources.first?.transcodingUrl else {
                throw ServerError(status: 0, message: "Jellyfin can't convert this for your device.")
            }
            target = url(path)
        } else {
            var query = [URLQueryItem(name: "static", value: "true"), URLQueryItem(name: "mediaSourceId", value: source.id)]
            if let token { query.append(URLQueryItem(name: "ApiKey", value: token)) }
            target = url("/Videos/\(itemID)/stream", query: query)
        }
        let subtitles = (source.mediaStreams ?? []).filter { $0.type == "Subtitle" && $0.isTextSubtitleStream == true }.map { track in
            JellyfinDownloadPlan.Subtitle(
                label: track.name,
                url: url("/Videos/\(itemID)/\(source.id)/Subtitles/\(track.index)/Stream.vtt",
                         query: token.map { [URLQueryItem(name: "ApiKey", value: $0)] } ?? []),
                isDefault: track.index == source.defaultSubtitleStreamIndex)
        }
        return JellyfinDownloadPlan(url: target, isHLS: isHLS, mediaSourceID: source.id, subtitles: subtitles)
    }

    private func stream(_ itemID: String, isAudio: Bool, name: String, info: JellyfinPlaybackInfo) throws -> JellyfinStream {
        guard let source = info.mediaSources.first else {
            throw ServerError(status: 404, message: "Jellyfin has no playable file for “\(name)”.")
        }
        let streams = source.mediaStreams ?? []
        var stream: JellyfinStream
        if source.supportsDirectPlay || source.supportsDirectStream || source.transcodingUrl == nil {
            var query = [URLQueryItem(name: "static", value: "true"), URLQueryItem(name: "mediaSourceId", value: source.id)]
            if let session = info.playSessionId { query.append(URLQueryItem(name: "playSessionId", value: session)) }
            if let token { query.append(URLQueryItem(name: "ApiKey", value: token)) }
            stream = JellyfinStream(url: url("/\(isAudio ? "Audio" : "Videos")/\(itemID)/stream", query: query), itemID: itemID,
                                    mediaSourceID: source.id, playSessionID: info.playSessionId,
                                    method: source.supportsDirectPlay ? .directPlay : .directStream)
            // The file plays as is: its default audio, and no subtitles until one is picked.
            stream.audioIndex = streams.first { $0.type == "Audio" && $0.isDefault == true }?.index
                ?? source.defaultAudioStreamIndex ?? streams.first { $0.type == "Audio" }?.index
        } else {
            // The transcoding URL already carries ApiKey, the play session and the chosen tracks.
            let url = url(source.transcodingUrl!)
            stream = JellyfinStream(url: url, itemID: itemID, mediaSourceID: source.id,
                                    playSessionID: info.playSessionId, method: .transcode)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func index(_ name: String) -> Int? {
                query.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value.flatMap { Int($0) }
            }
            stream.audioIndex = index("AudioStreamIndex") ?? source.defaultAudioStreamIndex
            stream.subtitleIndex = index("SubtitleStreamIndex").flatMap { $0 >= 0 ? $0 : nil }
            if !isAudio, Self.playsUnwrapped(source, audioIndex: stream.audioIndex, maxBitrate: maxStreamingBitrate) {
                var query = [URLQueryItem(name: "static", value: "true"), URLQueryItem(name: "mediaSourceId", value: source.id)]
                if let token { query.append(URLQueryItem(name: "ApiKey", value: token)) }
                stream.file = self.url("/Videos/\(itemID)/stream", query: query)
            }
        }
        stream.audioTracks = streams.filter { $0.type == "Audio" }
        stream.subtitleTracks = streams.filter { $0.type == "Subtitle" }
        if let index = stream.subtitleIndex, !stream.subtitleTracks.contains(where: { $0.index == index }) { stream.subtitleIndex = nil }
        return stream
    }

    /// An MKV whose video and chosen sound this device can play, within the quality you allow.
    static func playsUnwrapped(_ source: JellyfinMediaSource, audioIndex: Int?, maxBitrate: Int) -> Bool {
        let names = (source.container ?? "").lowercased().split(separator: ",")
        guard names.contains("mkv") || names.contains("matroska"), source.bitrate ?? 0 <= maxBitrate else { return false }
        let streams = source.mediaStreams ?? []
        guard let video = streams.first(where: { $0.type == "Video" })?.codec, ["h264", "hevc"].contains(video) else { return false }
        guard let sound = streams.first(where: { $0.type == "Audio" && $0.index == audioIndex }) else {
            return !streams.contains { $0.type == "Audio" }
        }
        return sound.isExternal != true && ["aac", "ac3", "eac3", "flac"].contains(sound.codec ?? "")
    }

    private func report(_ path: String, _ stream: JellyfinStream, position: TimeInterval, paused: Bool? = nil) async throws {
        var body: [String: Any] = ["ItemId": stream.itemID, "MediaSourceId": stream.mediaSourceID,
                                   "PositionTicks": Int64(position * 10_000_000), "PlayMethod": stream.method.rawValue, "CanSeek": true]
        if let id = stream.playSessionID { body["PlaySessionId"] = id }
        if let paused { body["IsPaused"] = paused }
        _ = try await post(path, json: body)
    }

    func reportStart(_ stream: JellyfinStream, position: TimeInterval) async throws {
        try await report("/Sessions/Playing", stream, position: position)
    }

    func reportProgress(_ stream: JellyfinStream, position: TimeInterval, paused: Bool) async throws {
        try await report("/Sessions/Playing/Progress", stream, position: position, paused: paused)
    }

    /// Saves the resume point (or marks the item played near the end).
    func reportStopped(_ stream: JellyfinStream, position: TimeInterval) async throws {
        try await report("/Sessions/Playing/Stopped", stream, position: position)
    }

    func setPlayed(_ itemID: String, _ played: Bool) async throws {
        guard let userID else { return }
        _ = try await send(request(played ? "POST" : "DELETE", "/UserPlayedItems/\(itemID)", query: [URLQueryItem(name: "userId", value: userID)]))
    }

    // MARK: Images (public; no token needed)

    enum ImageKind: String { case primary = "Primary", backdrop = "Backdrop", thumb = "Thumb", logo = "Logo" }

    func imageURL(itemID: String, kind: ImageKind = .primary, tag: String?, maxWidth: Int = 600) -> URL? {
        guard let tag else { return nil }
        return url("/Items/\(itemID)/Images/\(kind.rawValue)", query: [URLQueryItem(name: "tag", value: tag),
                                                                        URLQueryItem(name: "maxWidth", value: String(maxWidth)),
                                                                        URLQueryItem(name: "quality", value: "90")])
    }

    /// Scrub thumbnails for a media source: the smallest resolution at least `minWidth` wide
    /// (else the largest there is). Sheets need the token, as AsyncImage can't send headers.
    func trickplay(_ item: JellyfinItem, mediaSourceID: String, minWidth: Int = 240) -> Trickplay? {
        guard let resolutions = item.trickplay?[mediaSourceID]?.values, !resolutions.isEmpty else { return nil }
        let sorted = resolutions.sorted { $0.width < $1.width }
        guard let info = sorted.first(where: { $0.width >= minWidth }) ?? sorted.last, info.thumbnailCount > 0 else { return nil }
        let perSheet = max(info.tileWidth * info.tileHeight, 1)
        let sheetCount = (info.thumbnailCount + perSheet - 1) / perSheet
        var query = [URLQueryItem(name: "mediaSourceId", value: mediaSourceID)]
        if let token { query.append(URLQueryItem(name: "ApiKey", value: token)) }
        let sheets = (0..<sheetCount).map { url("/Videos/\(item.id)/Trickplay/\(info.width)/\($0).jpg", query: query) }
        return Trickplay(width: info.width, height: info.height, columns: info.tileWidth, rows: info.tileHeight,
                         count: info.thumbnailCount, interval: Double(info.interval) / 1000, sheets: sheets)
    }

    func personImageURL(_ person: JellyfinPerson, maxWidth: Int = 200) -> URL? {
        imageURL(itemID: person.id, tag: person.primaryImageTag, maxWidth: maxWidth)
    }

    func chapterImageURL(itemID: String, index: Int, tag: String?, maxWidth: Int = 400) -> URL? {
        guard let tag else { return nil }
        return url("/Items/\(itemID)/Images/Chapter/\(index)", query: [URLQueryItem(name: "tag", value: tag),
                                                                    URLQueryItem(name: "maxWidth", value: String(maxWidth))])
    }

    /// Poster: the item's own, else its series' or album's.
    func posterURL(_ item: JellyfinItem, maxWidth: Int = 500) -> URL? {
        if let tag = item.imageTags?.primary { return imageURL(itemID: item.id, tag: tag, maxWidth: maxWidth) }
        if let id = item.seriesId, let tag = item.seriesPrimaryImageTag { return imageURL(itemID: id, tag: tag, maxWidth: maxWidth) }
        if let id = item.albumId, let tag = item.albumPrimaryImageTag { return imageURL(itemID: id, tag: tag, maxWidth: maxWidth) }
        return nil
    }

    /// Wide art for hero rows: a backdrop (own or parent's), else the poster.
    func backdropURL(_ item: JellyfinItem, maxWidth: Int = 1600) -> URL? {
        if let tag = item.backdropImageTags?.first { return imageURL(itemID: item.id, kind: .backdrop, tag: tag, maxWidth: maxWidth) }
        if let id = item.parentBackdropItemId, let tag = item.parentBackdropImageTags?.first {
            return imageURL(itemID: id, kind: .backdrop, tag: tag, maxWidth: maxWidth)
        }
        return posterURL(item, maxWidth: maxWidth)
    }
}

// MARK: - Remote control

/// Another Jellyfin player this account can control, and what it's playing.
struct JellyfinSession: Decodable, Identifiable, Sendable {
    struct PlayState: Decodable, Sendable {
        var positionTicks: Int64?
        var isPaused: Bool?
    }
    var id: String
    var deviceId: String?
    var deviceName: String?
    var client: String?
    var supportsRemoteControl: Bool?
    var nowPlayingItem: JellyfinItem?
    var playState: PlayState?

    var position: TimeInterval { Double(playState?.positionTicks ?? 0) / 10_000_000 }
}

extension JellyfinAPI {
    /// Players that accept commands, without this one.
    func remoteSessions() async throws -> [JellyfinSession] {
        var query = [URLQueryItem(name: "activeWithinSeconds", value: "960")]
        if let userID { query.append(URLQueryItem(name: "controllableByUserId", value: userID)) }
        let sessions: [JellyfinSession] = try await get("/Sessions", query: query)
        return sessions.filter { $0.supportsRemoteControl == true && $0.deviceId != deviceID }
    }

    /// PlayPause, Stop, NextTrack, PreviousTrack or Seek.
    func control(session id: String, _ command: String, seekTo: TimeInterval? = nil) async throws {
        let query = seekTo.map { [URLQueryItem(name: "seekPositionTicks", value: String(Int64($0 * 10_000_000)))] } ?? []
        _ = try await send(request("POST", "/Sessions/\(id)/Playing/\(command)", query: query))
    }

    /// VolumeUp, VolumeDown or ToggleMute.
    func command(session id: String, _ command: String) async throws {
        _ = try await send(request("POST", "/Sessions/\(id)/Command/\(command)"))
    }
}
