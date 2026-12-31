import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Trakt (api.trakt.tv, API v2): sign-in with a device code, scrobbling what's played, and
/// the watch history. Every request sends the app's client ID (`trakt-api-key`) and
/// `trakt-api-version: 2`; signed-in calls add the user's bearer token.
struct TraktAPI: Sendable {
    static let base = URL(string: "https://api.trakt.tv")!
    /// Trakt's out-of-band redirect, used by apps without a web callback.
    static let redirectURI = "urn:ietf:wg:oauth:2.0:oob"

    var clientID: String
    var clientSecret: String
    var accessToken: String?
    var session: URLSession = .shared
    var base: URL = TraktAPI.base

    // MARK: Requests

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil, signed: Bool = false) -> URLRequest {
        var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Transfuse/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        request.setValue("2", forHTTPHeaderField: "trakt-api-version")
        if signed, let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw ServerError(status: 0, message: "Couldn't reach Trakt: \(error.localizedDescription)")
        }
    }

    private func checked(_ request: URLRequest) async throws -> Data {
        let (data, status) = try await send(request)
        guard (200..<300).contains(status) else { throw Self.error(status, data) }
        return data
    }

    static func error(_ status: Int, _ data: Data) -> ServerError {
        let detail = (try? JSONDecoder().decode([String: String].self, from: data))?["error_description"]
        let message: String
        switch status {
        case 401: message = "Trakt needs you to sign in again."
        case 403: message = "Trakt refused the app's client ID. Check it in Settings › API Keys."
        case 420: message = "Your Trakt account is over its list or item limit."
        case 423: message = "Your Trakt account is locked."
        case 429: message = "Trakt is rate-limiting the app; try again in a minute."
        default: message = detail ?? "Trakt answered \(status)."
        }
        return ServerError(status: status, message: message)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(text)"))
        }
        return d
    }()

    // MARK: Device sign-in

    /// Step 1: a code for the person to enter at `verificationUrl` (trakt.tv/activate).
    func deviceCode() async throws -> TraktDeviceCode {
        let body = try Self.encoder.encode(["client_id": clientID])
        return try Self.decoder.decode(TraktDeviceCode.self, from: await checked(request("POST", "/oauth/device/code", body: body)))
    }

    /// Step 2, every `interval` seconds until it isn't `.pending`.
    func pollDeviceToken(_ deviceCode: String) async throws -> TraktDevicePoll {
        let body = try Self.encoder.encode(["code": deviceCode, "client_id": clientID, "client_secret": clientSecret])
        let (data, status) = try await send(request("POST", "/oauth/device/token", body: body))
        switch status {
        case 200: return .authorized(try Self.decoder.decode(TraktTokens.self, from: data))
        case 400: return .pending
        case 429: return .slowDown
        case 404: throw ServerError(status: 404, message: "Trakt didn't recognise the sign-in code. Start again.")
        case 409: throw ServerError(status: 409, message: "That code was already used. Start again.")
        case 410: throw ServerError(status: 410, message: "The code expired before it was entered. Start again.")
        case 418: throw ServerError(status: 418, message: "Sign-in was declined on Trakt.")
        default: throw Self.error(status, data)
        }
    }

    /// New tokens from the refresh token (which Trakt then invalidates: store the new one).
    func refresh(_ refreshToken: String) async throws -> TraktTokens {
        let body = try Self.encoder.encode(["refresh_token": refreshToken, "client_id": clientID, "client_secret": clientSecret,
                                            "redirect_uri": Self.redirectURI, "grant_type": "refresh_token"])
        return try Self.decoder.decode(TraktTokens.self, from: await checked(request("POST", "/oauth/token", body: body)))
    }

    func revoke(_ token: String) async {
        guard let body = try? Self.encoder.encode(["token": token, "client_id": clientID, "client_secret": clientSecret]) else { return }
        _ = try? await send(request("POST", "/oauth/revoke", body: body))
    }

    // MARK: Signed in

    func settings() async throws -> TraktSettings {
        try Self.decoder.decode(TraktSettings.self, from: await checked(request("GET", "/users/settings", signed: true)))
    }

    /// Start (playing or resumed), pause, or stop (closed or finished). Trakt marks the item
    /// watched when a stop arrives above 80%. A duplicate within the last hour answers 409,
    /// returned as nil.
    @discardableResult
    func scrobble(_ action: TraktScrobbleAction, item: TraktItem, progress: Double) async throws -> TraktScrobbleResult? {
        var body = item.json
        body["progress"] = (min(max(progress, 0), 1) * 10000).rounded() / 100
        body["app_version"] = "1.0"
        let data = try JSONSerialization.data(withJSONObject: body)
        let (response, status) = try await send(request("POST", "/scrobble/\(action.rawValue)", body: data, signed: true))
        if status == 409 { return nil }
        guard (200..<300).contains(status) else { throw Self.error(status, response) }
        return try Self.decoder.decode(TraktScrobbleResult.self, from: response)
    }

    /// Marks items watched (DVR recordings watched elsewhere, or by hand).
    func addToHistory(_ item: TraktItem, watchedAt: Date) async throws {
        var entry = item.historyEntry
        entry["watched_at"] = ISO8601DateFormatter().string(from: watchedAt)
        let key = item.isMovie ? "movies" : (item.showEpisode != nil ? "shows" : "episodes")
        let data = try JSONSerialization.data(withJSONObject: [key: [entry]])
        _ = try await checked(request("POST", "/sync/history", body: data, signed: true))
    }

    /// Recently watched, newest first.
    func history(limit: Int = 20) async throws -> [TraktHistoryEntry] {
        let data = try await checked(request("GET", "/sync/history", query: [URLQueryItem(name: "limit", value: String(limit))], signed: true))
        return try Self.decoder.decode([TraktHistoryEntry].self, from: data)
    }
}

// MARK: - Models

struct TraktDeviceCode: Decodable, Sendable, Equatable {
    var deviceCode: String
    var userCode: String
    var verificationUrl: String
    var expiresIn: Int
    var interval: Int
}

enum TraktDevicePoll: Sendable, Equatable {
    case pending, slowDown, authorized(TraktTokens)
}

struct TraktTokens: Codable, Sendable, Equatable {
    var accessToken: String
    var refreshToken: String
    /// Seconds from `createdAt` (24 hours for new sign-ins since March 2025).
    var expiresIn: Int
    var createdAt: Int

    var expiresAt: Date { Date(timeIntervalSince1970: TimeInterval(createdAt + expiresIn)) }
    func needsRefresh(at now: Date = Date()) -> Bool { expiresAt.timeIntervalSince(now) < 15 * 60 }
}

struct TraktSettings: Decodable, Sendable {
    struct User: Decodable, Sendable {
        var username: String
        var name: String?
        var vip: Bool?
    }
    var user: User
}

enum TraktScrobbleAction: String, Sendable {
    case start, pause, stop
}

struct TraktIDs: Codable, Hashable, Sendable {
    var trakt: Int? = nil
    var slug: String? = nil
    var imdb: String? = nil
    var tmdb: Int? = nil
    var tvdb: Int? = nil

    var isEmpty: Bool { trakt == nil && imdb == nil && tmdb == nil && tvdb == nil && slug == nil }

    var json: [String: Any] {
        var out: [String: Any] = [:]
        if let trakt { out["trakt"] = trakt }
        if let slug { out["slug"] = slug }
        if let imdb { out["imdb"] = imdb }
        if let tmdb { out["tmdb"] = tmdb }
        if let tvdb { out["tvdb"] = tvdb }
        return out
    }
}

/// What was watched, as Trakt identifies it: a movie, an episode by its own ids, or an
/// episode by its show and number (DVR recordings matched on TheTVDB).
struct TraktItem: Hashable, Sendable {
    struct ShowEpisode: Hashable, Sendable {
        var show: TraktIDs
        var showTitle: String?
        var season: Int
        var number: Int
    }

    var isMovie = false
    var title: String? = nil
    var year: Int? = nil
    var ids = TraktIDs()
    var showEpisode: ShowEpisode? = nil

    static func movie(title: String?, year: Int?, ids: TraktIDs) -> TraktItem { TraktItem(isMovie: true, title: title, year: year, ids: ids) }
    static func episode(ids: TraktIDs) -> TraktItem { TraktItem(ids: ids) }
    static func episode(show: TraktIDs, title: String?, season: Int, number: Int) -> TraktItem {
        TraktItem(showEpisode: .init(show: show, showTitle: title, season: season, number: number))
    }

    var canScrobble: Bool { !ids.isEmpty || showEpisode.map { !$0.show.isEmpty } ?? false }

    /// The scrobble body's item part.
    var json: [String: Any] {
        if isMovie {
            var movie: [String: Any] = ["ids": ids.json]
            if let title { movie["title"] = title }
            if let year { movie["year"] = year }
            return ["movie": movie]
        }
        if let showEpisode {
            var show: [String: Any] = ["ids": showEpisode.show.json]
            if let title = showEpisode.showTitle { show["title"] = title }
            return ["show": show, "episode": ["season": showEpisode.season, "number": showEpisode.number]]
        }
        return ["episode": ["ids": ids.json]]
    }

    /// The /sync/history entry (shows carry their season and episode inside).
    var historyEntry: [String: Any] {
        if let showEpisode {
            return ["ids": showEpisode.show.json,
                    "seasons": [["number": showEpisode.season, "episodes": [["number": showEpisode.number]]]]]
        }
        return ["ids": ids.json]
    }
}

struct TraktScrobbleResult: Decodable, Sendable {
    var id: Int?
    var action: String
    var progress: Double
}

struct TraktHistoryEntry: Decodable, Identifiable, Sendable {
    struct Movie: Decodable, Sendable { var title: String; var year: Int? }
    struct Show: Decodable, Sendable { var title: String; var year: Int? }
    struct Episode: Decodable, Sendable { var season: Int; var number: Int; var title: String? }

    var id: Int
    var watchedAt: Date
    var action: String
    var type: String
    var movie: Movie?
    var show: Show?
    var episode: Episode?

    var title: String {
        if let movie { return movie.title }
        if let show, let episode { return "\(show.title) · S\(episode.season) E\(episode.number)" }
        return show?.title ?? "Watched"
    }
}

// MARK: - The app's Trakt account

/// Signs in with a device code (the person approves on trakt.tv/activate), keeps the tokens
/// fresh (Keychain), and scrobbles what's played. Without the app's client ID and secret
/// (Settings › API Keys) it stays unavailable.
@MainActor
@Observable
final class TraktConnection {
    enum State: Equatable {
        case needsKeys, signedOut, signingIn(TraktDeviceCode), signedIn
        case failed(String)
    }

    private(set) var state: State = .signedOut
    private(set) var username: String?
    private(set) var recent: [TraktHistoryEntry] = []
    /// What the last scrobble did, for the player ("Scrobbling to Trakt").
    private(set) var lastScrobble: String?

    @ObservationIgnored private var tokens: TraktTokens?
    @ObservationIgnored private var signIn: Task<Void, Never>?
    @ObservationIgnored var session: URLSession = .shared
    private let defaults: UserDefaults
    private static let tokenAccount = "trakt:tokens"
    private static let userKey = "TraktUsername"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = Keychain.read(account: Self.tokenAccount), let data = saved.data(using: .utf8),
           let tokens = try? JSONDecoder().decode(TraktTokens.self, from: data) {
            self.tokens = tokens
            username = defaults.string(forKey: Self.userKey)
        }
        updateState()
    }

    var isSignedIn: Bool { state == .signedIn }

    private var api: TraktAPI? {
        guard let id = APIKeys.value(.traktClientID), let secret = APIKeys.value(.traktClientSecret) else { return nil }
        return TraktAPI(clientID: id, clientSecret: secret, accessToken: tokens?.accessToken, session: session)
    }

    /// Re-reads the key slots (after they change in Settings).
    func updateState() {
        if api == nil {
            state = .needsKeys
        } else if case .signingIn = state {
            return
        } else {
            state = tokens == nil ? .signedOut : .signedIn
        }
    }

    // MARK: Signing in

    /// Gets a code to show, then polls in the background until it's approved, declined or expired.
    func beginSignIn() async {
        guard let api else { state = .needsKeys; return }
        signIn?.cancel()
        do {
            let code = try await api.deviceCode()
            state = .signingIn(code)
            signIn = Task { await self.waitForApproval(code) }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func cancelSignIn() {
        signIn?.cancel()
        signIn = nil
        state = tokens == nil ? .signedOut : .signedIn
        updateState()
    }

    private func waitForApproval(_ code: TraktDeviceCode) async {
        var interval = max(code.interval, 1)
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let api else { return }
            do {
                switch try await api.pollDeviceToken(code.deviceCode) {
                case .pending: continue
                case .slowDown: interval += 1
                case .authorized(let tokens):
                    save(tokens)
                    state = .signedIn
                    await loadProfile()
                    return
                }
            } catch {
                state = .failed(error.localizedDescription)
                return
            }
        }
        if !Task.isCancelled { state = .failed("The code expired before it was entered. Start again.") }
    }

    func signOut() async {
        signIn?.cancel()
        if let api, let token = tokens?.accessToken { await api.revoke(token) }
        tokens = nil
        username = nil
        recent = []
        Keychain.delete(account: Self.tokenAccount)
        defaults.removeObject(forKey: Self.userKey)
        updateState()
    }

    private func save(_ new: TraktTokens) {
        tokens = new
        if let data = try? JSONEncoder().encode(new), let text = String(data: data, encoding: .utf8) {
            Keychain.save(text, account: Self.tokenAccount)
        }
    }

    /// A client with a current token, refreshing it first when it's about to expire.
    private func signedAPI() async -> TraktAPI? {
        guard var api, let current = tokens else { return nil }
        if current.needsRefresh() {
            do {
                let fresh = try await refreshed(current, using: api)
                api.accessToken = fresh.accessToken
            } catch let error as ServerError where error.status == 400 || error.status == 401 {
                // The refresh token was revoked or already used: sign in again.
                tokens = nil
                Keychain.delete(account: Self.tokenAccount)
                state = .failed("Trakt signed you out. Sign in again.")
                return nil
            } catch {
                return nil // offline: try again next time
            }
        }
        return api
    }

    @ObservationIgnored private var refreshing: Task<TraktTokens, Error>?

    /// A refresh token works once, so everyone who needs a new one waits for the same request.
    private func refreshed(_ current: TraktTokens, using api: TraktAPI) async throws -> TraktTokens {
        if let refreshing { return try await refreshing.value }
        let task = Task {
            defer { refreshing = nil }
            let fresh = try await api.refresh(current.refreshToken)
            // Unless signed out in the meantime.
            if tokens?.refreshToken == current.refreshToken { save(fresh) }
            return fresh
        }
        refreshing = task
        return try await task.value
    }

    func loadProfile() async {
        guard let api = await signedAPI() else { return }
        if let settings = try? await api.settings() {
            username = settings.user.username
            defaults.set(settings.user.username, forKey: Self.userKey)
        }
        recent = (try? await api.history(limit: 10)) ?? recent
    }

    // MARK: Scrobbling

    /// Tells Trakt what's playing. Failures never interrupt playback.
    func scrobble(_ action: TraktScrobbleAction, item: TraktItem?, progress: Double) async {
        guard let item, item.canScrobble, isSignedIn, let api = await signedAPI() else { return }
        do {
            if let result = try await api.scrobble(action, item: item, progress: progress) {
                lastScrobble = result.action == "scrobble" ? "Marked watched on Trakt" : nil
            }
        } catch {
            lastScrobble = nil
        }
    }

    func markWatched(_ item: TraktItem, at date: Date = Date()) async throws {
        guard let api = await signedAPI() else { throw ServerError(status: 401, message: "Sign in to Trakt first.") }
        try await api.addToHistory(item, watchedAt: date)
    }
}

extension MediaIdentity {
    /// The Trakt item to scrobble: the episode's or movie's own ids, else the show and number.
    var traktItem: TraktItem? {
        let own = TraktIDs(imdb: imdb, tmdb: tmdb, tvdb: tvdb)
        if !isEpisode { return own.isEmpty ? nil : .movie(title: title, year: year, ids: own) }
        if !own.isEmpty { return .episode(ids: own) }
        let show = TraktIDs(imdb: showIMDb, tmdb: showTMDb, tvdb: showTVDB)
        guard !show.isEmpty, let season, let episode else { return nil }
        return .episode(show: show, title: title, season: season, number: episode)
    }
}
