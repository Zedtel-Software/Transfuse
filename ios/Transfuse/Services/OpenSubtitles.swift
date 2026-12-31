import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OpenSubtitles.com REST API (api.opensubtitles.com/api/v1). Every request sends the app's
/// `Api-Key` and a `User-Agent` naming the app. Searching is free; downloads are 5 a day per
/// address without an account and more once signed in (20 for a free account, up to 1000
/// for VIP), counted by the server and reported back with each download.
struct OpenSubtitlesAPI: Sendable {
    static let defaultHost = "api.opensubtitles.com"
    static let userAgent = "Transfuse v1.0"

    var apiKey: String
    /// The signed-in user's token (from /login).
    var token: String?
    /// The host /login tells signed-in users to use (VIP accounts get their own).
    var host: String = OpenSubtitlesAPI.defaultHost
    var session: URLSession = .shared
    var scheme = "https"

    private func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host.components(separatedBy: ":").first
        if let port = host.components(separatedBy: ":").dropFirst().first.flatMap(Int.init) { parts.port = port }
        parts.path = "/api/v1" + path
        if !query.isEmpty { parts.queryItems = query }
        return parts.url!
    }

    private func request(_ method: String, _ url: URL, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let status: Int
        do {
            let (d, response) = try await session.data(for: request)
            data = d
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw ServerError(status: 0, message: "Couldn't reach OpenSubtitles: \(error.localizedDescription)")
        }
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(Message.self, from: data))?.text
            switch status {
            case 401: throw ServerError(status: 401, message: message ?? "OpenSubtitles didn't accept the API key or sign-in.")
            case 406: throw ServerError(status: 406, message: message ?? "Download limit reached for today.")
            case 429: throw ServerError(status: 429, message: "OpenSubtitles is rate-limiting the app; try again in a moment.")
            default: throw ServerError(status: status, message: message ?? "OpenSubtitles answered \(status).")
            }
        }
        return data
    }

    private struct Message: Decodable {
        var message: String?
        var errors: [String]?
        var text: String? { message ?? errors?.first }
    }

    /// Subtitles for a movie or episode. Parameters go in alphabetical order, lowercase,
    /// with IMDb ids as bare numbers, as the API asks (anything else is redirected).
    func search(_ query: SubtitleQuery) async throws -> [SubtitleResult] {
        let data = try await send(request("GET", url("/subtitles", query: query.queryItems)))
        struct Page: Decodable { var data: [SubtitleResult] }
        return try JSONDecoder().decode(Page.self, from: data).data
    }

    /// Signs in for a larger download allowance.
    func login(username: String, password: String) async throws -> OpenSubtitlesLogin {
        let body = try JSONEncoder().encode(["username": username, "password": password])
        return try JSONDecoder().decode(OpenSubtitlesLogin.self, from: await send(request("POST", url("/login"), body: body)))
    }

    func logout() async {
        _ = try? await send(request("DELETE", url("/logout")))
    }

    /// A temporary link (about 3 hours) to one subtitle file, and what's left of today's allowance.
    func download(fileID: Int) async throws -> SubtitleDownload {
        let body = try JSONSerialization.data(withJSONObject: ["file_id": fileID])
        return try JSONDecoder().decode(SubtitleDownload.self, from: await send(request("POST", url("/download"), body: body)))
    }

    /// The subtitle file itself (SRT unless asked otherwise).
    func fetch(_ link: URL) async throws -> Data {
        do {
            return try await session.data(from: link).0
        } catch {
            throw ServerError(status: 0, message: "Couldn't download the subtitles: \(error.localizedDescription)")
        }
    }
}

struct SubtitleQuery: Hashable, Sendable {
    var query: String? = nil
    var imdbID: String? = nil
    var tmdbID: Int? = nil
    /// Episodes: the show's ids with season and episode numbers.
    var parentImdbID: String? = nil
    var parentTmdbID: Int? = nil
    var season: Int? = nil
    var episode: Int? = nil
    /// ISO 639-1 codes ("en", "fr", "pt-br").
    var languages: [String] = []
    var type: String? = nil

    /// "tt0944947" and "0944947" → "944947".
    static func bareIMDb(_ id: String?) -> String? {
        guard let id else { return nil }
        let digits = id.lowercased().replacingOccurrences(of: "tt", with: "").drop { $0 == "0" }
        return digits.isEmpty ? nil : String(digits)
    }

    var queryItems: [URLQueryItem] {
        var items: [(String, String)] = []
        if let episode { items.append(("episode_number", String(episode))) }
        if let id = Self.bareIMDb(imdbID) { items.append(("imdb_id", id)) }
        if !languages.isEmpty { items.append(("languages", languages.map { $0.lowercased() }.sorted().joined(separator: ","))) }
        if let id = Self.bareIMDb(parentImdbID) { items.append(("parent_imdb_id", id)) }
        if let parentTmdbID { items.append(("parent_tmdb_id", String(parentTmdbID))) }
        if let query, !query.isEmpty { items.append(("query", query.lowercased())) }
        if let season { items.append(("season_number", String(season))) }
        if let tmdbID { items.append(("tmdb_id", String(tmdbID))) }
        if let type { items.append(("type", type)) }
        return items.sorted { $0.0 < $1.0 }.map { URLQueryItem(name: $0.0, value: $0.1) }
    }
}

struct SubtitleResult: Decodable, Identifiable, Hashable, Sendable {
    struct Attributes: Decodable, Hashable, Sendable {
        struct File: Decodable, Hashable, Sendable {
            var fileId: Int
            var fileName: String?
            enum CodingKeys: String, CodingKey { case fileId = "file_id", fileName = "file_name" }
        }
        struct Uploader: Decodable, Hashable, Sendable {
            var name: String?
            var rank: String?
        }
        var language: String?
        var release: String?
        var downloadCount: Int?
        var hearingImpaired: Bool?
        var fps: Double?
        var fromTrusted: Bool?
        var aiTranslated: Bool?
        var machineTranslated: Bool?
        var ratings: Double?
        var uploader: Uploader?
        var files: [File]

        enum CodingKeys: String, CodingKey {
            case language, release, fps, ratings, uploader, files
            case downloadCount = "download_count", hearingImpaired = "hearing_impaired", fromTrusted = "from_trusted"
            case aiTranslated = "ai_translated", machineTranslated = "machine_translated"
        }
    }

    var id: String
    var attributes: Attributes

    var fileID: Int? { attributes.files.first?.fileId }
    var languageCode: String { attributes.language ?? "" }
    /// "English" from "en".
    var languageName: String { Locale.current.localizedString(forIdentifier: languageCode) ?? languageCode.uppercased() }
    var release: String { attributes.release ?? attributes.files.first?.fileName ?? "Subtitles" }
    var isMachineMade: Bool { attributes.aiTranslated == true || attributes.machineTranslated == true }
}

struct OpenSubtitlesLogin: Decodable, Sendable {
    struct User: Decodable, Sendable {
        var allowedDownloads: Int?
        var level: String?
        var vip: Bool?
        enum CodingKeys: String, CodingKey { case allowedDownloads = "allowed_downloads", level, vip }
    }
    var token: String
    var user: User?
    /// The API host to use from now on ("vip-api.opensubtitles.com" for VIP accounts).
    var baseUrl: String?
    enum CodingKeys: String, CodingKey { case token, user, baseUrl = "base_url" }
}

struct SubtitleDownload: Decodable, Sendable {
    var link: URL
    var fileName: String?
    var requests: Int?
    var remaining: Int?
    var message: String?
    var resetTime: String?
    enum CodingKeys: String, CodingKey { case link, requests, remaining, message, fileName = "file_name", resetTime = "reset_time" }
}

// MARK: - Subtitle files

/// One subtitle on screen, from `start` to `end` (seconds), with its line breaks kept.
struct SubtitleCue: Hashable, Sendable {
    var start: TimeInterval
    var end: TimeInterval
    var text: String
}

enum SubtitleFile {
    /// SRT or WebVTT. Formatting tags are dropped; line breaks stay.
    static func parse(_ data: Data) -> [SubtitleCue] {
        // Older SRTs are often Windows-1252, not UTF-8.
        var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var cues: [SubtitleCue] = []
        for block in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[timing].components(separatedBy: "-->")
            guard times.count == 2, let start = PodcastTranscript.timestamp(times[0]), let end = PodcastTranscript.timestamp(times[1]), end > start else { continue }
            let body = lines[(timing + 1)...]
                .map { $0.replacingOccurrences(of: "<[^>]+>|\\{\\\\[^}]*\\}", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if !body.isEmpty { cues.append(SubtitleCue(start: start, end: end, text: body)) }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// The cue on screen at `time` (cues are sorted by start).
    static func cue(at time: TimeInterval, in cues: [SubtitleCue], offset: TimeInterval = 0) -> SubtitleCue? {
        let t = time - offset
        var low = 0, high = cues.count - 1, found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= t { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        guard let i = found else { return nil }
        // Overlapping cues: the latest one that's still showing.
        for j in stride(from: i, through: max(0, i - 3), by: -1) where cues[j].end > t { return cues[j] }
        return nil
    }
}

// MARK: - The app's OpenSubtitles account

/// The app's key, an optional sign-in (Keychain), and the subtitle languages to look for.
@MainActor
@Observable
final class OpenSubtitlesConnection {
    private(set) var username: String?
    private(set) var remaining: Int?
    var languages: [String] {
        didSet { defaults.set(languages, forKey: Keys.languages) }
    }
    @ObservationIgnored var session: URLSession = .shared
    private let defaults: UserDefaults
    private enum Keys {
        static let user = "OpenSubtitlesUser", host = "OpenSubtitlesHost", languages = "OpenSubtitlesLanguages"
        static let token = "opensubtitles:token"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        username = defaults.string(forKey: Keys.user)
        let preferred = Locale.preferredLanguages.prefix(2).compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        languages = defaults.stringArray(forKey: Keys.languages) ?? Array(Set(preferred.isEmpty ? ["en"] : preferred)).sorted()
    }

    var isAvailable: Bool { APIKeys.hasOpenSubtitles }

    var api: OpenSubtitlesAPI? {
        guard let key = APIKeys.value(.openSubtitlesAPIKey) else { return nil }
        return OpenSubtitlesAPI(apiKey: key, token: Keychain.read(account: Keys.token),
                                host: defaults.string(forKey: Keys.host) ?? OpenSubtitlesAPI.defaultHost, session: session)
    }

    func signIn(username: String, password: String) async throws {
        guard let api else { throw ServerError(status: 0, message: "Add an OpenSubtitles API key first.") }
        let login = try await api.login(username: username, password: password)
        Keychain.save(login.token, account: Keys.token)
        defaults.set(username, forKey: Keys.user)
        if let host = login.baseUrl, !host.isEmpty { defaults.set(host, forKey: Keys.host) } else { defaults.removeObject(forKey: Keys.host) }
        self.username = username
        remaining = login.user?.allowedDownloads
    }

    func signOut() async {
        await api?.logout()
        forgetSignIn()
    }

    private func forgetSignIn() {
        Keychain.delete(account: Keys.token)
        defaults.removeObject(forKey: Keys.user)
        defaults.removeObject(forKey: Keys.host)
        username = nil
        remaining = nil
    }

    /// Runs `work` signed in. A sign-in that has run out is forgotten: recognised by the same
    /// request working without it, so a bad API key doesn't sign you out.
    private func signedIn<T: Sendable>(_ work: (OpenSubtitlesAPI) async throws -> T) async throws -> T {
        guard let api else { throw ServerError(status: 0, message: "Add an OpenSubtitles API key in Settings › API Keys.") }
        do {
            return try await work(api)
        } catch let error as ServerError where error.status == 401 && api.token != nil {
            var anonymous = api
            anonymous.token = nil
            anonymous.host = OpenSubtitlesAPI.defaultHost
            let result = try await work(anonymous)
            forgetSignIn()
            return result
        }
    }

    func search(_ query: SubtitleQuery) async throws -> [SubtitleResult] {
        var query = query
        if query.languages.isEmpty { query.languages = languages }
        let asked = query
        let results = try await signedIn { try await $0.search(asked) }
        // Trusted, human-made and popular first.
        return results.sorted {
            ($0.isMachineMade ? 1 : 0, $0.attributes.fromTrusted == true ? 0 : 1, -($0.attributes.downloadCount ?? 0))
                < ($1.isMachineMade ? 1 : 0, $1.attributes.fromTrusted == true ? 0 : 1, -($1.attributes.downloadCount ?? 0))
        }
    }

    /// Downloads and parses one result.
    func cues(for result: SubtitleResult) async throws -> [SubtitleCue] {
        guard let api, let fileID = result.fileID else { throw ServerError(status: 0, message: "This subtitle has no file.") }
        let download = try await signedIn { try await $0.download(fileID: fileID) }
        remaining = download.remaining
        let cues = SubtitleFile.parse(try await api.fetch(download.link))
        guard !cues.isEmpty else { throw ServerError(status: 0, message: "The subtitle file was empty or not SRT/WebVTT.") }
        return cues
    }
}

extension MediaIdentity {
    /// The best OpenSubtitles search for this: by id when there is one, else by title (and
    /// the season and episode for shows).
    var subtitleQuery: SubtitleQuery {
        if !isEpisode {
            if imdb != nil || tmdb != nil { return SubtitleQuery(imdbID: imdb, tmdbID: imdb == nil ? tmdb : nil, type: "movie") }
            return SubtitleQuery(query: [title, year.map(String.init)].compactMap { $0 }.joined(separator: " "), type: "movie")
        }
        if let imdb { return SubtitleQuery(imdbID: imdb, type: "episode") }
        if let tmdb { return SubtitleQuery(tmdbID: tmdb, type: "episode") }
        if let season, let episode {
            if showIMDb != nil || showTMDb != nil {
                return SubtitleQuery(parentImdbID: showIMDb, parentTmdbID: showIMDb == nil ? showTMDb : nil, season: season, episode: episode, type: "episode")
            }
            return SubtitleQuery(query: title, season: season, episode: episode, type: "episode")
        }
        return SubtitleQuery(query: [title, episodeTitle].compactMap { $0 }.joined(separator: " "), type: "episode")
    }
}
