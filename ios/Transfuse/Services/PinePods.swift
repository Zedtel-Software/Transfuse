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
    }

    struct Episode: Decodable, Sendable {
        var episodeid: Int
        var episodeurl: String
        var listenduration: Double?
        var completed: Bool?
        var isYoutube: Bool?
        var episodeduration: Double?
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
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw ServerError(status: status, message: status == 401 ? "PinePods refused the API key." : "PinePods answered \(status).")
        }
        return data
    }
}
