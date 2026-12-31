import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The parts of a PinePods server's API used to share subscriptions and positions.
struct PinePodsAPI: Sendable {
    var base: URL
    var key: String

    struct Show: Decodable, Sendable {
        var podcastid: Int
        var feedurl: String
        var podcastname: String?
        var artworkurl: String?
        var description: String?
        var author: String?
    }

    struct Episode: Decodable, Sendable {
        var episodeid: Int
        var episodeurl: String
        var listenduration: Double?
        var completed: Bool?
        var isYoutube: Bool?
        var episodeduration: Double?
        /// The server holds a copy of the audio.
        var downloaded: Bool?
        var episodetitle: String?
        var episodedescription: String?
        var episodeartwork: String?
        var episodepubdate: String?
    }

    /// "2026-12-23T21:00:00", with or without a zone; a space is allowed for the T. UTC.
    static func date(_ value: String) -> Date? {
        let text = String(value.prefix(19)).replacingOccurrences(of: " ", with: "T")
        return ISO8601DateFormatter().date(from: text + "Z")
    }

    /// A stretch PinePods marked, in seconds of its own copy of the audio.
    struct Segment: Decodable, Hashable, Sendable {
        var kind: String
        var start_time: Double
        var end_time: Double
        /// "active" and "confirmed" are skipped; "pending" is waiting for review.
        var status: String?
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// The server's key casing varies ("Episodeurl", "feedurl", "is_youtube").
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            let name = path.last!.stringValue.lowercased()
            return AnyKey(stringValue: name == "is_youtube" ? "isYoutube" : name)
        }
        return try decoder.decode(type, from: data)
    }

    /// A place in an episode where the words were said.
    struct Moment: Decodable, Hashable, Sendable {
        var start: Double?
        var text: String
    }

    struct QuoteHit: Decodable, Sendable {
        struct Source: Decodable, Sendable {
            var episodetitle: String
            var podcastname: String
            var episodeurl: String
            var feedurl: String?
            var episodeduration: Double?
        }
        var episode: Source
        var moments: [Moment]
    }

    /// The server's copy of an episode's audio. The player can't send headers, so the key is in the address.
    func streamURL(episode: Episode, user: Int) -> URL? {
        var root = base.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        var parts = URLComponents(string: root + "/api/data/stream/\(episode.episodeid)")
        parts?.queryItems = [URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "user_id", value: String(user))]
        return parts?.url
    }

    /// The marked stretches, unless they were found on a different copy than the server now has.
    func segments(episode: Episode, user: Int) async throws -> [Segment] {
        struct Reply: Decodable { var segments: [Segment]; var ad_audio: String? }
        let path = "/api/data/episode_skip_segments?episode_id=\(episode.episodeid)&user_id=\(user)"
        let reply = try Self.decode(Reply.self, from: try await send(path))
        return reply.ad_audio == "mismatch" ? reply.segments.filter { $0.kind != "ad" } : reply.segments
    }

    /// The transcript the server made of an episode (empty until it has one).
    func transcript(episode: Episode, user: Int) async throws -> [TranscriptCue] {
        struct Line: Decodable { var start: Double; var text: String; var speaker: String? }
        struct Stored: Decodable {
            var lines: [Line]
            enum CodingKeys: String, CodingKey { case segments }
            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: CodingKeys.self)
                // Stored as JSON, which some versions send as text.
                if let text = try? box.decode(String.self, forKey: .segments) {
                    lines = (try? JSONDecoder().decode([Line].self, from: Data(text.utf8))) ?? []
                } else {
                    lines = (try? box.decode([Line].self, forKey: .segments)) ?? []
                }
            }
        }
        struct Reply: Decodable { var transcript: Stored? }
        let path = "/api/data/episode_transcript?episode_id=\(episode.episodeid)&user_id=\(user)"
        let reply = try Self.decode(Reply.self, from: try await send(path))
        return (reply.transcript?.lines ?? []).map {
            TranscriptCue(start: $0.start, speaker: $0.speaker, text: $0.text.trimmingCharacters(in: .whitespaces))
        }
    }

    /// Searches what was said, across your transcribed episodes.
    func quotes(_ term: String) async throws -> [QuoteHit] {
        struct Reply: Decodable { var results: [QuoteHit] }
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "limit", value: "15")]
        let encoded = (query.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        return try Self.decode(Reply.self, from: try await send("/api/data/transcripts/search?" + encoded)).results
    }

    /// Which position wins. `base` is what both sides last agreed on: the side that moved
    /// since then is the newer one. When both moved, or nothing was agreed, the further one.
    static func merge(local: TimeInterval, remote: TimeInterval, base: TimeInterval?) -> TimeInterval {
        if let base {
            if abs(local - base) < 2 { return remote }
            if abs(remote - base) < 2 { return local }
        }
        return max(local, remote)
    }

    /// Whether an episode counts as played. `agreed` is what both sides last said: the side
    /// that has changed since is the one to believe. Nil before they've ever agreed.
    static func played(local: Bool, remote: Bool, agreed: Bool?) -> Bool {
        guard let agreed else { return local || remote }
        return local != agreed ? local : remote
    }

    func userID() async throws -> Int {
        struct Reply: Decodable { var retrieved_id: Int? }
        let reply = try Self.decode(Reply.self, from: try await send("/api/data/get_user"))
        guard let id = reply.retrieved_id else {
            throw ServerError(status: 0, message: "PinePods didn't recognise that key.")
        }
        return id
    }

    func shows(user: Int) async throws -> [Show] {
        struct Reply: Decodable { var pods: [Show]? }
        return try Self.decode(Reply.self, from: try await send("/api/data/return_pods/\(user)")).pods ?? []
    }

    func episodes(user: Int, show: Int) async throws -> [Episode] {
        struct Reply: Decodable { var episodes: [Episode]? }
        let path = "/api/data/podcast_episodes?user_id=\(user)&podcast_id=\(show)&limit=200&offset=0"
        return try Self.decode(Reply.self, from: try await send(path)).episodes ?? []
    }

    func record(position: TimeInterval, episode: Episode, user: Int) async throws {
        _ = try await send("/api/data/record_listen_duration", body: [
            "episode_id": episode.episodeid, "user_id": user, "listen_duration": Int(position),
            "is_youtube": episode.isYoutube ?? false, "episode_duration": Int(episode.episodeduration ?? 0),
        ])
    }

    func complete(_ episode: Episode, user: Int) async throws {
        _ = try await send("/api/data/mark_episode_completed", body: [
            "episode_id": episode.episodeid, "user_id": user, "is_youtube": episode.isYoutube ?? false,
        ])
    }

    func uncomplete(_ episode: Episode, user: Int) async throws {
        _ = try await send("/api/data/mark_episode_uncompleted", body: [
            "episode_id": episode.episodeid, "user_id": user, "is_youtube": episode.isYoutube ?? false,
        ])
    }

    private func send(_ path: String, body: [String: Any]? = nil) async throws -> Data {
        var root = base.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        guard let url = URL(string: root + path) else { throw ServerError(status: 0, message: "That server address isn't valid.") }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "Api-Key")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        try await HomeCheck.shared.allow(url)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw ServerError(status: status, message: status == 401 ? "PinePods refused the API key." : "PinePods answered \(status).")
        }
        return data
    }
}
