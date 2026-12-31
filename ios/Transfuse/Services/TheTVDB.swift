import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// TheTVDB API v4 (api4.thetvdb.com/v4): series artwork and episode data for DVR recordings,
/// which arrive with only a title and an air date. `/login` trades the project's API key
/// (plus a subscriber PIN for user-supported keys) for a bearer token valid for a month.
actor TVDBClient {
    static let base = URL(string: "https://api4.thetvdb.com/v4")!

    let apiKey: String
    let pin: String?
    private let session: URLSession
    private let base: URL
    private var token: String?
    private var tokenDate: Date?

    init(apiKey: String, pin: String? = nil, session: URLSession = .shared, base: URL = TVDBClient.base) {
        self.apiKey = apiKey
        self.pin = pin?.isEmpty == true ? nil : pin
        self.session = session
        self.base = base
    }

    private struct Envelope<T: Decodable>: Decodable {
        var data: T
    }

    /// A token, signing in when there's none or it's near its month (renewed after 25 days).
    private func bearer() async throws -> String {
        if let token, let tokenDate, Date().timeIntervalSince(tokenDate) < 25 * 86400 { return token }
        var body = ["apikey": apiKey]
        if let pin { body["pin"] = pin }
        var request = URLRequest(url: base.appendingPathComponent("login"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, status) = try await send(request)
        guard status == 200 else {
            throw ServerError(status: status, message: status == 401 ? "TheTVDB didn't accept the API key (or PIN)." : "TheTVDB answered \(status).")
        }
        struct Login: Decodable { var token: String }
        let login = try JSONDecoder().decode(Envelope<Login>.self, from: data).data
        token = login.token
        tokenDate = Date()
        return login.token
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw ServerError(status: 0, message: "Couldn't reach TheTVDB: \(error.localizedDescription)")
        }
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!)
        request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var (data, status) = try await send(request)
        if status == 401 {
            // The token was revoked early: sign in once more.
            token = nil
            request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
            (data, status) = try await send(request)
        }
        if status == 404 { throw ServerError(status: 404, message: "Not on TheTVDB.") }
        guard status == 200 else { throw ServerError(status: status, message: "TheTVDB answered \(status).") }
        return try JSONDecoder().decode(Envelope<T>.self, from: data).data
    }

    /// Series (or movies) by name; `year` narrows remakes.
    func search(_ query: String, type: String = "series", year: Int? = nil, limit: Int = 10) async throws -> [TVDBSearchResult] {
        var items = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "type", value: type), URLQueryItem(name: "limit", value: String(limit))]
        if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
        return try await get("search", query: items)
    }

    /// The episode that aired on a day (yyyy-mm-dd, the series' local date).
    func episode(seriesID: Int, airDate: String) async throws -> TVDBEpisode? {
        struct Page: Decodable { var episodes: [TVDBEpisode]? }
        let page: Page = try await get("series/\(seriesID)/episodes/default", query: [URLQueryItem(name: "page", value: "0"),
                                                                                       URLQueryItem(name: "airDate", value: airDate)])
        return page.episodes?.first
    }

    func series(_ id: Int) async throws -> TVDBSeries { try await get("series/\(id)") }
}

struct TVDBSearchResult: Decodable, Hashable, Sendable {
    var tvdbID: String?
    var name: String
    var type: String?
    var year: String?
    var imageURL: String?
    var thumbnail: String?
    var overview: String?
    var network: String?
    var aliases: [String]?
    var remoteIDs: [RemoteID]?

    struct RemoteID: Decodable, Hashable, Sendable {
        var id: String
        var sourceName: String?
    }

    enum CodingKeys: String, CodingKey {
        case tvdbID = "tvdb_id", name, type, year, imageURL = "image_url", thumbnail, overview, network, aliases, remoteIDs = "remote_ids"
    }

    var id: Int? { tvdbID.flatMap(Int.init) }
    var imdbID: String? { remoteIDs?.first { $0.sourceName == "IMDB" }?.id }
}

struct TVDBEpisode: Decodable, Hashable, Sendable {
    var id: Int
    var seriesId: Int?
    var name: String?
    var aired: String?
    var seasonNumber: Int?
    var number: Int?
    var overview: String?
    var image: String?
    var runtime: Int?
}

struct TVDBSeries: Decodable, Hashable, Sendable {
    var id: Int
    var name: String
    var image: String?
    var year: String?
    var overview: String?
}

/// What TheTVDB says about one DVR recording.
struct TVDBMatch: Codable, Hashable, Sendable {
    var seriesID: Int
    var seriesName: String
    var poster: URL?
    var imdbID: String?
    var episodeID: Int?
    var episodeName: String?
    var season: Int?
    var episode: Int?
    var overview: String?
    var still: URL?

    /// "S2 E5 · The Long Night".
    var episodeLabel: String? {
        let number = season.flatMap { s in episode.map { "S\(s) E\($0)" } }
        return [number, episodeName].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }

    /// For Trakt and OpenSubtitles.
    var identity: MediaIdentity {
        MediaIdentity(isEpisode: true, title: seriesName, episodeTitle: episodeName, tvdb: episodeID, showIMDb: imdbID, showTVDB: seriesID,
                      season: season, episode: episode)
    }

    /// For Trakt: the episode by its TheTVDB id, else the show and number.
    var traktItem: TraktItem {
        if let episodeID { return .episode(ids: TraktIDs(tvdb: episodeID)) }
        if let season, let episode { return .episode(show: TraktIDs(tvdb: seriesID), title: seriesName, season: season, number: episode) }
        return .episode(show: TraktIDs(tvdb: seriesID), title: seriesName, season: 0, number: 0)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Looks up DVR recordings on TheTVDB (by title, then the episode that aired that day) and
/// remembers the answers on disk, so each recording is only looked up once.
@MainActor
@Observable
final class TVDBMetadata {
    private(set) var matches: [String: TVDBMatch] = [:]
    @ObservationIgnored private var misses: Set<String> = []
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var client: TVDBClient?
    @ObservationIgnored private var clientKey: String?
    @ObservationIgnored var session: URLSession = .shared
    private let cacheURL: URL

    init(cacheDirectory: URL? = nil) {
        let dir = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheURL = dir.appendingPathComponent("tvdb-matches.json")
        if let data = try? Data(contentsOf: cacheURL), let saved = try? JSONDecoder().decode([String: TVDBMatch].self, from: data) {
            matches = saved
        }
    }

    var isAvailable: Bool { APIKeys.hasTVDB }

    nonisolated static func key(title: String, airDate: Date, timeZone: TimeZone) -> String {
        "\(title.lowercased())|\(day(airDate, timeZone: timeZone))"
    }

    /// yyyy-mm-dd in the broadcaster's zone (TheTVDB air dates are the local day).
    nonisolated static func day(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func match(title: String, airDate: Date, timeZone: TimeZone = .current) -> TVDBMatch? {
        matches[Self.key(title: title, airDate: airDate, timeZone: timeZone)]
    }

    /// Looks a recording up (once). Titles like "The Late Brief (New)" are tidied first.
    @discardableResult
    func lookUp(title: String, airDate: Date, timeZone: TimeZone = .current) async -> TVDBMatch? {
        let key = Self.key(title: title, airDate: airDate, timeZone: timeZone)
        if let known = matches[key] { return known }
        guard !misses.contains(key), !inFlight.contains(key), let client = currentClient() else { return nil }
        inFlight.insert(key)
        defer { inFlight.remove(key) }
        let name = Self.cleanTitle(title)
        do {
            guard let series = try await client.search(name).first(where: { $0.id != nil }), let seriesID = series.id else {
                misses.insert(key)
                return nil
            }
            // A failure here saves nothing, so it is asked again.
            let episode = try await client.episode(seriesID: seriesID, airDate: Self.day(airDate, timeZone: timeZone))
            let found = TVDBMatch(seriesID: seriesID, seriesName: series.name, poster: (series.imageURL ?? series.thumbnail).flatMap(URL.init(string:)),
                                  imdbID: series.imdbID, episodeID: episode?.id, episodeName: episode?.name, season: episode?.seasonNumber,
                                  episode: episode?.number, overview: episode?.overview ?? series.overview,
                                  still: episode?.image.flatMap(URL.init(string:)))
            matches[key] = found
            save()
            return found
        } catch {
            return nil // offline or a bad key: try again later
        }
    }

    func forget() {
        matches = [:]
        misses = []
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private func currentClient() -> TVDBClient? {
        guard let key = APIKeys.value(.tvdbAPIKey) else { return nil }
        let pin = APIKeys.value(.tvdbPIN)
        let id = key + "|" + (pin ?? "")
        if client == nil || clientKey != id {
            client = TVDBClient(apiKey: key, pin: pin, session: session)
            clientKey = id
        }
        return client
    }

    private func save() {
        if let data = try? JSONEncoder().encode(matches) { try? data.write(to: cacheURL, options: .atomic) }
    }

    /// Drops guide decorations: "(New)", "- Live", "S01E02", trailing years in brackets.
    nonisolated static func cleanTitle(_ title: String) -> String {
        var t = title
        for pattern in ["\\((new|live|hd|repeat|r)\\)", "\\b[sS]\\d{1,2}\\s?[eE]\\d{1,3}\\b", "\\s[-–:]\\s(new|live)$", "\\(\\d{4}\\)$"] {
            t = t.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–:")))
    }
}
