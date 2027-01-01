import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // Linux (ios/Checks); part of Foundation on Apple platforms
#endif

// Client for Diffuse (github.com/Zedtel-Software/Diffuse). JSON under /api/v1; see its README.

// MARK: - Models

struct ServerStatus: Decodable, Sendable {
    var name: String
    /// Stable across address changes (also in its Bonjour TXT record).
    var id: String?
    var product: String
    var version: String
    var passwordRequired: Bool
    var signedIn: Bool
    var tuners: Int?
    var recordingNow: Int?
    var storage: [ServerStorage]?
    var exportFormats: [String: String]?
    /// Servers with per-stream VPN routing.
    var vpnExits: Bool?
    var exits: Int?
    /// Where the server is reached away from home (its --public-url), when it has one.
    var publicUrl: String?
    var httpsPort: Int?
    /// The server has an APNs key (or relay) and can send push notifications.
    var pushNotifications: Bool?
}

/// `POST /devices`: this app install, for push notifications.
struct ServerDevice: Codable, Hashable, Sendable {
    var token: String
    var environment: String
    var name: String?
    var profile: String?
    var events: [String]?
}

/// A VPN location on the server that streams can be routed through (no secrets).
struct ServerExit: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var country: String?
    /// wireguard, socks5 or http.
    var kind: String
    var endpoint: String?

    /// 🇺🇸 from "US"; 🌐 without a country.
    var flag: String {
        guard let code = country?.uppercased(), code.count == 2, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return "🌐" }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1A5 + $0.value) }))
    }

    var kindLabel: String {
        switch kind {
        case "wireguard": "WireGuard"
        case "socks5": "SOCKS5 proxy"
        case "http": "HTTP proxy"
        default: kind
        }
    }
}

/// A new exit: a WireGuard config from the VPN provider, or a SOCKS5 / HTTP proxy address
/// (an OpenVPN location is a Gluetun container's HTTP proxy).
struct NewServerExit: Encodable, Sendable {
    var name: String
    var country: String?
    var kind: String
    var wireguard: String?
    var proxyUrl: String?
}

/// Where traffic through an exit appears to come from.
struct ServerExitLocation: Decodable, Hashable, Sendable {
    var ip: String
    var country: String
    var latencyMs: Int
}

struct ServerSegment: Codable, Hashable, Sendable {
    var kind: String
    var start: Double
    var end: Double
}

struct ServerRecording: Decodable, Identifiable, Hashable, Sendable {
    enum Status: String, Decodable, Sendable {
        case scheduled, recording, completed, stopped, failed, cancelled, unknown

        init(from decoder: Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    var id: String
    var title: String
    var channelId: String?
    var channelName: String?
    var seriesId: String?
    var programmeId: String?
    var description: String?
    var start: Date
    var durationSeconds: Int
    var status: Status
    var error: String?
    var target: String
    var capturedSeconds: Double
    var bytes: Int64
    var commercials: [ServerSegment]?
    var commercialStatus: String?
    var uploadStatus: String?
    var startedAt: Date?
    var endedAt: Date?
    var playlistUrl: String?
    /// Whose recording it is ("" or nil = everyone's).
    var profile: String?

    var end: Date { start.addingTimeInterval(TimeInterval(durationSeconds)) }
    var isFinished: Bool { status == .completed || status == .stopped }
    /// Recording now, or finished with video to play.
    var hasVideo: Bool { playlistUrl != nil }
}

struct ServerChannel: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var source: String? = nil
    var streamUrl: String? = nil
    var library: Bool? = nil
    var number: String?
    var name: String
    var group: String?
    var logo: String?
    /// The VPN exit the server fetches this channel through (nil = directly).
    var exit: String?
    /// How many days of the provider's archive Diffuse can play (nil = none, or an older Diffuse).
    var catchupDays: Int? = nil
}

struct ServerQuote: Decodable, Hashable, Sendable {
    var itemId: String
    var title: String
    var show: String?
    var start: Double
    var text: String
}

struct ServerProgramme: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var channelId: String
    var title: String
    var subTitle: String?
    var description: String?
    var category: String?
    var episode: String?
    var start: Date
    var stop: Date

    func isOn(at date: Date) -> Bool { start <= date && date < stop }
}

/// A live TV session on the server (`POST /live`). `viewer` identifies this app for keepalives.
struct ServerLiveSession: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var channelId: String
    var channelName: String
    var startedAt: Date
    var recordingId: String?
    var viewers: Int
    var viewer: String?
    var playlistUrl: String
    /// Set when the server is keeping the channel for Time Warp.
    var rewindMinutes: Int? = nil
    /// Set on a catch-up session: the past time it plays.
    var from: Date? = nil
}

struct ServerSeries: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var channelId: String?
    var streamUrl: String?
    var weekdays: [Int]
    var startLocal: String
    var durationSeconds: Int
    var timeZone: String
    var target: String?
    var exit: String?
    var profile: String?
    /// Keep only this many finished episodes (nil or 0 = all).
    var keepLatest: Int?
    var cancelled: Bool?
    /// Follows the guide rather than days and times.
    var guide: Bool?
    var newOnly: Bool?

    var isActive: Bool { cancelled != true }
}

/// `PATCH /series/{id}`: only the fields set are changed. "" clears target, exit and profile.
struct ServerSeriesPatch: Encodable, Sendable {
    var title: String? = nil
    var channelId: String? = nil
    var weekdays: [Int]? = nil
    var startLocal: String? = nil
    var durationSeconds: Int? = nil
    var timeZone: String? = nil
    var target: String? = nil
    var exit: String? = nil
    var profile: String? = nil
    var keepLatest: Int? = nil
}

struct ServerConflict: Decodable, Hashable, Sendable {
    var start: Date
    var end: Date
    var recordings: [String]
    var tuners: Int
}

struct ServerConflicts: Decodable, Sendable {
    var tuners: Int
    var conflicts: [ServerConflict]
}

struct ServerStorage: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var kind: String // local, path, rclone
    var path: String
    var active: Bool
    var online: Bool
    var freeBytes: UInt64
    var totalBytes: UInt64
    var error: String?
    /// Added from an app (flag targets and the Local DVR can't be removed).
    var removable: Bool?

    var isCloud: Bool { kind == "rclone" }
}

/// What the server can set up for recording storage (`GET /storage/rclone`).
struct ServerRcloneInfo: Decodable, Sendable {
    var available: Bool
    var version: String?
    var remotes: [String]
    var backends: [ServerStorageBackend]
}

/// A kind of network or cloud storage, with the settings its form needs.
struct ServerStorageBackend: Decodable, Identifiable, Hashable, Sendable {
    var type: String
    var name: String
    var description: String
    var fields: [ServerStorageField]
    var folderHint: String
    var id: String { type }
}

struct ServerStorageField: Decodable, Identifiable, Hashable, Sendable {
    var key: String
    var label: String
    var placeholder: String?
    var required: Bool?
    var secret: Bool?
    var options: [String]?
    var id: String { key }
}

/// `POST /storage`: a folder on the server, an existing rclone remote (`path` = "remote:folder"),
/// or a new remote from a backend's settings.
struct NewServerStorage: Encodable, Sendable {
    var name: String
    var kind: String // "path" or "rclone"
    var path: String? = nil
    var backend: String? = nil
    var settings: [String: String]? = nil
    var folder: String? = nil
}

struct ServerExport: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var recordingId: String
    var format: String
    var status: String // queued, running, ready, failed
    var bytes: Int64
    var error: String?
    var downloadUrl: String?
}

struct NewServerRecording: Encodable, Sendable {
    var title: String
    var channelId: String?
    /// From the guide: the server takes title, start and length from the programme.
    var programmeId: String? = nil
    var streamUrl: String?
    var start: Date
    var durationSeconds: Int
    var force: Bool?
    /// VPN exit for a stream URL without a channel (channels use their own).
    var exit: String? = nil
    /// Whose recording it is; filled in with the active profile when nil.
    var profile: String? = nil
}

struct NewServerSeries: Encodable, Sendable {
    var title: String
    var channelId: String?
    var streamUrl: String?
    /// 0 = Sunday … 6 = Saturday.
    var weekdays: [Int]
    var startLocal: String
    var durationSeconds: Int
    var timeZone: String
    var profile: String? = nil
    var keepLatest: Int? = nil
}

/// An error answered by the server (`{"error": "…"}`), or a transport failure.
struct ServerError: LocalizedError, Sendable {
    var status: Int
    var message: String
    /// Filled in for `409` when scheduling would need more tuners than the server has.
    var conflicts: [ServerConflict] = []

    var errorDescription: String? { message }
    var isUnauthorized: Bool { status == 401 }
    var isConflict: Bool { status == 409 && !conflicts.isEmpty }
}

// MARK: - Dates

/// Go writes RFC 3339 with up to nine fractional digits ("2026-10-10T18:52:32.889123456-04:00").
enum ServerDate {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let whole: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ text: String) -> Date? {
        guard let dot = text.firstIndex(of: ".") else { return whole.date(from: text) }
        // Keep at most three fractional digits; Foundation's parser expects milliseconds.
        let digits = text[text.index(after: dot)...].prefix { $0.isNumber }
        let zone = text[text.index(after: dot)...].dropFirst(digits.count)
        let millis = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
        return fractional.date(from: String(text[..<dot]) + "." + millis + String(zone))
    }

    static func string(_ date: Date) -> String { whole.string(from: date) }
}

extension JSONDecoder {
    static let transfuse: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = ServerDate.parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an RFC 3339 date: \(text)")
            }
            return date
        }
        return decoder
    }()
}

extension JSONEncoder {
    static let transfuse: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ServerDate.string(date))
        }
        return encoder
    }()
}

// MARK: - Is it home?

/// The home address is usually plain HTTP on a private network, and on somebody else's network
/// that address is somebody else's machine. So before a sign-in goes there, whatever answers
/// is asked, without one, for the server's id. An HTTPS address proves itself.
///
/// The id is no secret: this stops a network that doesn't know it, not one set up to
/// imitate this server. Only HTTPS does that.
final class HomeCheck: @unchecked Sendable {
    static let shared = HomeCheck()
    /// How long an answer counts. A network change ends it sooner.
    static let trust: TimeInterval = 30

    private let lock = NSLock()
    private var home: URL?
    private var id: String?
    private var answered: Date?

    /// The saved home address and the id of the server there; nil when there is none.
    func protect(_ url: URL?, id: String?) {
        lock.withLock {
            if url != home || id != self.id { answered = nil }
            home = url
            self.id = id
        }
    }

    /// The network changed: ask again.
    func forget() {
        lock.withLock { answered = nil }
    }

    /// Throws, as for a server that's offline, if a sign-in mustn't go to `url`.
    func allow(_ url: URL, now: Date = Date(), ask: (URL) async -> String? = HomeCheck.serverID) async throws {
        let (home, id, answered) = lock.withLock { (self.home, self.id, self.answered) }
        guard let home, let id, url.scheme?.lowercased() == "http", Self.sameMachine(url, home) else { return }
        if let answered, now.timeIntervalSince(answered) < Self.trust { return }
        guard await ask(home) == id else {
            throw ServerError(status: 0, message: "Your Diffuse server isn't at \(home.host() ?? "its home address") on this network.")
        }
        lock.withLock { if self.home == home, self.id == id { self.answered = now } }
    }

    private static func sameMachine(_ a: URL, _ b: URL) -> Bool {
        a.host()?.lowercased() == b.host()?.lowercased() && (a.port ?? 80) == (b.port ?? 80)
    }

    static func serverID(_ url: URL) async -> String? {
        try? await TransfuseAPI(baseURL: url).status(timeout: 3).id
    }
}

// MARK: - Client

struct TransfuseAPI: Sendable {
    var baseURL: URL
    var token: String?
    var session: URLSession = TransfuseAPI.cookieless

    /// The app signs requests with its bearer token. The server also sets a session cookie
    /// for browsers; keeping it would keep requests signed in after Sign Out.
    static let cookieless: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return URLSession(configuration: configuration)
    }()

    /// "nas.local" → "http://nas.local:8000". Keeps an explicit scheme, port and path.
    static func normalise(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.scheme == "http" || parts.scheme == "https" else { return nil }
        if parts.port == nil && parts.scheme == "http" { parts.port = 8000 }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        let relative = URLComponents(string: path)
        parts.path += relative?.path ?? path
        let items = (relative?.queryItems ?? []) + query
        parts.queryItems = items.isEmpty ? nil : items
        return parts.url!
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil, timeout: TimeInterval = 20) -> URLRequest {
        var request = URLRequest(url: url("/api/v1" + path, query: query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        if token != nil, let url = request.url { try await HomeCheck.shared.allow(url) }
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            throw ServerError(status: 0, message: error.localizedDescription)
        }
        let (data, response) = result
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Body: Decodable { var error: String?; var conflicts: [ServerConflict]? }
            let body = try? JSONDecoder.transfuse.decode(Body.self, from: data)
            throw ServerError(status: status, message: body?.error ?? HTTPURLResponse.localizedString(forStatusCode: status).capitalized,
                              conflicts: body?.conflicts ?? [])
        }
        return data
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try JSONDecoder.transfuse.decode(T.self, from: await send(request("GET", path, query: query)))
    }

    private func call<T: Decodable>(_ method: String, _ path: String, body: some Encodable) async throws -> T {
        let data = try JSONEncoder.transfuse.encode(body)
        return try JSONDecoder.transfuse.decode(T.self, from: await send(request(method, path, body: data)))
    }

    private func call(_ method: String, _ path: String) async throws {
        _ = try await send(request(method, path))
    }

    // MARK: Endpoints

    func status() async throws -> ServerStatus { try await get("/status") }

    /// A quick look, to see which of the server's addresses answers from here.
    func status(timeout: TimeInterval) async throws -> ServerStatus {
        try JSONDecoder.transfuse.decode(ServerStatus.self, from: await send(request("GET", "/status", timeout: timeout)))
    }

    /// Returns the session token.
    /// Without a username it's the server's own password.
    func login(username: String = "", password: String, client: String) async throws -> String {
        struct Login: Encodable { var username: String; var password: String; var client: String }
        struct Token: Decodable { var token: String }
        let token: Token = try await call("POST", "/login", body: Login(username: username, password: password, client: client))
        return token.token
    }

    func logout() async throws { try await call("POST", "/logout") }

    func channels() async throws -> [ServerChannel] { try await get("/channels") }

    func recordings(_ statuses: [ServerRecording.Status] = []) async throws -> [ServerRecording] {
        let query = statuses.isEmpty ? [] : [URLQueryItem(name: "status", value: statuses.map(\.rawValue).joined(separator: ","))]
        return try await get("/recordings", query: query)
    }

    func recording(_ id: String) async throws -> ServerRecording { try await get("/recordings/\(id)") }

    func schedule(_ new: NewServerRecording) async throws -> ServerRecording { try await call("POST", "/recordings", body: new) }

    func stop(_ id: String) async throws -> ServerRecording { try await call("POST", "/recordings/\(id)/stop", body: [String: String]()) }

    func cancel(_ id: String) async throws -> ServerRecording { try await call("POST", "/recordings/\(id)/cancel", body: [String: String]()) }

    func delete(_ id: String) async throws { try await call("DELETE", "/recordings/\(id)") }

    func series() async throws -> [ServerSeries] { try await get("/series") }

    func scheduleSeries(_ new: NewServerSeries) async throws -> ServerSeries { try await call("POST", "/series", body: new) }

    func cancelSeries(_ id: String) async throws { try await call("DELETE", "/series/\(id)") }

    func updateSeries(_ id: String, _ patch: ServerSeriesPatch) async throws -> ServerSeries {
        try await call("PATCH", "/series/\(id)", body: patch)
    }

    /// Moves a recording to a profile ("" = everyone's).
    func setProfile(_ profile: String, forRecording id: String) async throws -> ServerRecording {
        try await call("PATCH", "/recordings/\(id)", body: ["profile": profile])
    }

    func conflicts() async throws -> ServerConflicts { try await get("/conflicts") }

    /// Where something was said, in the films and shows Diffuse has indexed.
    func quotes(_ term: String) async throws -> [ServerQuote] {
        struct Reply: Decodable { var hits: [ServerQuote] }
        let reply: Reply = try await get("/quotes", query: [URLQueryItem(name: "q", value: term)])
        return reply.hits
    }

    func sources() async throws -> SharedSources {
        // Plain decoding: these are the app's own keys, sent back as they were saved.
        try JSONDecoder().decode(SharedSources.self, from: await send(request("GET", "/sources", timeout: 6)))
    }

    func saveSources(_ sources: SharedSources) async throws {
        _ = try await send(request("PUT", "/sources", body: try JSONEncoder().encode(sources)))
    }

    func profiles() async throws -> [Profile] {
        try JSONDecoder().decode([Profile].self, from: await send(request("GET", "/profiles")))
    }

    func saveProfiles(_ profiles: [Profile]) async throws {
        _ = try await send(request("PUT", "/profiles", body: try JSONEncoder().encode(profiles)))
    }

    /// `result` is "ok", "wrong", "unset" or "locked". Older servers have no such call.
    struct PINAnswer: Decodable, Sendable { var result: String }
    private struct PINSaved: Decodable { var saved: Bool }

    func checkPIN(_ pin: String, profile: String) async throws -> PINAnswer {
        try await call("POST", "/profiles/pin/check", body: ["profile": profile, "pin": pin])
    }

    func setPIN(_ pin: String, current: String, profile: String) async throws {
        let _: PINSaved = try await call("PUT", "/profiles/pin", body: ["profile": profile, "pin": pin, "current": current])
    }

    func removePIN(current: String, profile: String) async throws {
        let _: PINSaved = try await call("DELETE", "/profiles/pin", body: ["profile": profile, "current": current])
    }

    /// The stations Diffuse provides; none when it has no provider set up.
    func radioStations() async throws -> [ServerStation] {
        struct Reply: Decodable { var stations: [ServerStation] }
        let reply: Reply = try await get("/radio")
        return reply.stations
    }

    func guide(from: Date, to: Date, channel: String? = nil) async throws -> [ServerProgramme] {
        var query = [URLQueryItem(name: "from", value: ServerDate.string(from)), URLQueryItem(name: "to", value: ServerDate.string(to))]
        if let channel { query.append(URLQueryItem(name: "channel", value: channel)) }
        return try await get("/guide", query: query)
    }

    /// Replaces the server's M3U channels with this playlist. Returns how many it read.
    func importChannels(playlist: Data) async throws -> Int {
        var upload = self.request("POST", "/channels/import", body: playlist, timeout: 120)
        upload.setValue("audio/x-mpegurl", forHTTPHeaderField: "Content-Type")
        struct Result: Decodable { var imported: Int }
        return try JSONDecoder.transfuse.decode(Result.self, from: await send(upload)).imported
    }

    /// The same, with the server fetching the playlist from an address.
    func importChannels(from url: String) async throws -> Int {
        let upload = self.request("POST", "/channels/import", body: try JSONEncoder.transfuse.encode(["url": url]), timeout: 120)
        struct Result: Decodable { var imported: Int }
        return try JSONDecoder.transfuse.decode(Result.self, from: await send(upload)).imported
    }

    /// Joins or starts the channel's live session. Answers once video is ready (can take seconds).
    /// `direct` asks for the channel's own stream, relayed: much quicker to start.
    /// `from` plays the past instead, out of the provider's archive (only for channels with
    /// `catchupDays`: an older Diffuse would ignore it and tune live).
    func watchLive(channelID: String, direct: Bool = false, rewind: Int = 0, from: Date? = nil) async throws -> ServerLiveSession {
        struct Tune: Encodable { var channelId: String; var direct: Bool?; var rewind: Int?; var from: Date? }
        var tune = self.request("POST", "/live", body: try JSONEncoder.transfuse.encode(Tune(channelId: channelID, direct: direct ? true : nil,
                                                                              rewind: rewind > 0 ? rewind : nil, from: from)))
        tune.timeoutInterval = 40
        return try JSONDecoder.transfuse.decode(ServerLiveSession.self, from: await send(tune))
    }

    struct TimeWarp: Decodable, Sendable {
        var tuners: Int
        var used: Int
        /// Minutes kept, by channel id.
        var channels: [String: Int]
    }

    func timeWarp() async throws -> TimeWarp {
        try JSONDecoder().decode(TimeWarp.self, from: await send(request("GET", "/timewarp")))
    }

    func setTimeWarp(channelID: String, minutes: Int) async throws -> TimeWarp {
        let body = try JSONEncoder().encode(["minutes": minutes])
        return try JSONDecoder().decode(TimeWarp.self, from: await send(request("PUT", "/timewarp/\(channelID)", body: body)))
    }

    /// Keepalive; throws a 410 `ServerError` (with the reason) once the session has ended.
    func keepAlive(_ session: ServerLiveSession) async throws {
        _ = try await send(request("GET", "/live/\(session.id)", query: [URLQueryItem(name: "viewer", value: session.viewer ?? "")]))
    }

    func leaveLive(_ session: ServerLiveSession) async throws {
        _ = try await send(request("DELETE", "/live/\(session.id)", query: [URLQueryItem(name: "viewer", value: session.viewer ?? "")]))
    }

    func livePlaylistURL(for session: ServerLiveSession) -> URL {
        url(session.playlistUrl, query: token.map { [URLQueryItem(name: "token", value: $0)] } ?? [])
    }

    // MARK: VPN exits

    func exits() async throws -> [ServerExit] { try await get("/exits") }

    func createExit(_ new: NewServerExit) async throws -> ServerExit { try await call("POST", "/exits", body: new) }

    func deleteExit(_ id: String) async throws { try await call("DELETE", "/exits/\(id)") }

    func checkExit(_ id: String) async throws -> ServerExitLocation {
        var check = request("POST", "/exits/\(id)/check")
        check.timeoutInterval = 30
        return try JSONDecoder.transfuse.decode(ServerExitLocation.self, from: await send(check))
    }

    /// Routes channels through an exit (nil = directly). Applies to live TV started afterwards and
    /// to recordings when they start.
    func setExit(_ exit: String?, forChannels ids: [String]) async throws {
        struct Body: Encodable { var channelIds: [String]; var exit: String }
        let data = try JSONEncoder.transfuse.encode(Body(channelIds: ids, exit: exit ?? ""))
        _ = try await send(request("PUT", "/channels/exit", body: data))
    }

    /// What a player opens to play `upstream` through `exit`: the server's relay, which
    /// rewrites playlists so every segment follows. The token rides in the query.
    func relayURL(_ upstream: URL, exit: String) -> URL {
        // Strict encoding: URLComponents leaves "+" as is, which the server's query parser
        // reads as a space (signed CDN URLs often contain "+").
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s }
        var query = [URLQueryItem(name: "exit", value: encode(exit)), URLQueryItem(name: "url", value: encode(upstream.absoluteString))]
        if let token { query.append(URLQueryItem(name: "token", value: encode(token))) }
        var parts = URLComponents(url: url("/api/v1/relay"), resolvingAgainstBaseURL: false)!
        parts.percentEncodedQueryItems = query
        return parts.url!
    }

    func storage() async throws -> [ServerStorage] { try await get("/storage") }

    func registerDevice(_ device: ServerDevice) async throws -> ServerDevice { try await call("POST", "/devices", body: device) }

    func deleteDevice(_ token: String) async throws { try await call("DELETE", "/devices/\(token)") }

    /// Sends a test notification now; the error says why APNs refused it.
    func testDevice(_ token: String) async throws { try await call("POST", "/devices/\(token)/test") }

    func rcloneInfo() async throws -> ServerRcloneInfo { try await get("/storage/rclone") }

    /// Adds storage once the server has written to it (an error says why it couldn't).
    func addStorage(_ new: NewServerStorage) async throws -> ServerStorage { try await call("POST", "/storage", body: new) }

    func checkStorage(_ id: String) async throws -> ServerStorage {
        try await call("POST", "/storage/\(id)/check", body: [String: String]())
    }

    func deleteStorage(_ id: String) async throws { try await call("DELETE", "/storage/\(id)") }

    func setActiveStorage(_ id: String) async throws -> [ServerStorage] {
        try await call("PUT", "/storage/active", body: ["id": id])
    }

    func startExport(_ recordingID: String, format: String) async throws -> ServerExport {
        try await call("POST", "/recordings/\(recordingID)/exports", body: ["format": format])
    }

    func export(_ id: String) async throws -> ServerExport { try await get("/exports/\(id)") }

    /// Downloads a ready export to a temporary file named like the recording.
    func download(_ export: ServerExport, suggestedName: String) async throws -> URL {
        guard let path = export.downloadUrl else { throw ServerError(status: 409, message: "The export isn't ready yet.") }
        var request = URLRequest(url: url(path))
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if token != nil, let url = request.url { try await HomeCheck.shared.allow(url) }
        let (file, response) = try await session.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ServerError(status: status, message: "Download failed (\(status)).") }
        let ext = export.format == "mkv" ? "mkv" : "mp4"
        let safe = suggestedName.replacingOccurrences(of: "/", with: "-")
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).\(ext)")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    /// HLS playlist for AVPlayer. The token rides in the query; the server carries it onto segment URLs.
    func playlistURL(for recording: ServerRecording) -> URL? {
        guard let path = recording.playlistUrl else { return nil }
        return url(path, query: token.map { [URLQueryItem(name: "token", value: $0)] } ?? [])
    }

    /// Server-sent `recording` events; ends when the connection drops.
    func events() -> AsyncThrowingStream<ServerRecording, Error> {
        var events = self.request("GET", "/events")
        events.timeoutInterval = 3600
        events.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let session = self.session, request = events
        let signedIn = token != nil
        return AsyncThrowingStream { continuation in
            #if canImport(FoundationNetworking)
            // swift-corelibs-foundation (Linux checks) has no URLSession.bytes.
            continuation.finish(throwing: ServerError(status: 0, message: "Event streams need Apple's URLSession."))
            _ = (session, request, signedIn)
            #else
            let task = Task {
                do {
                    if signedIn, let url = request.url { try await HomeCheck.shared.allow(url) }
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else { throw ServerError(status: status, message: "Event stream refused (\(status)).") }
                    var event = ""
                    for try await line in bytes.lines {
                        if line.hasPrefix("event:") {
                            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:"), event == "recording" {
                            let json = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
                            if let recording = try? JSONDecoder.transfuse.decode(ServerRecording.self, from: json) {
                                continuation.yield(recording)
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
            #endif
        }
    }
}

struct ServerStation: Decodable, Identifiable, Hashable, Sendable {
    var name: String
    var genre: String
    var url: URL
    var kind: String?
    var id: URL { url }
}
