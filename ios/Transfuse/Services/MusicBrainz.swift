import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Who played in which band. Jellyfin doesn't know; MusicBrainz does.
enum MusicBrainz {
    struct Member: Hashable, Sendable {
        var person: String
        var band: String
    }

    private struct Artist: Decodable {
        var id: String
        var name: String
        var type: String?
        var score: Int?
    }
    private struct Search: Decodable { var artists: [Artist] }
    private struct Relation: Decodable {
        var type: String
        var artist: Artist?
    }
    private struct Lookup: Decodable { var relations: [Relation]? }

    /// Bands a person was in, or a band's members.
    static func members(matching term: String) async throws -> [Member] {
        var parts = URLComponents(string: "https://musicbrainz.org/ws/2/artist")!
        parts.queryItems = [URLQueryItem(name: "query", value: term), URLQueryItem(name: "limit", value: "1"),
                            URLQueryItem(name: "fmt", value: "json")]
        let found = try JSONDecoder().decode(Search.self, from: try await get(parts.url!))
        guard let artist = found.artists.first, (artist.score ?? 0) >= 90 else { return [] }
        // MusicBrainz allows one request a second.
        try await Task.sleep(for: .seconds(1.1))
        let url = URL(string: "https://musicbrainz.org/ws/2/artist/\(artist.id)?inc=artist-rels&fmt=json")!
        return try members(of: artist.name, isPerson: artist.type == "Person", from: try await get(url))
    }

    static func members(of name: String, isPerson: Bool, from data: Data) throws -> [Member] {
        let relations = try JSONDecoder().decode(Lookup.self, from: data).relations ?? []
        var seen = Set<Member>()
        return relations.compactMap { relation in
            guard relation.type == "member of band", let other = relation.artist else { return nil }
            let member = isPerson ? Member(person: name, band: other.name) : Member(person: other.name, band: name)
            return seen.insert(member).inserted ? member : nil
        }
    }

    private static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Transfuse/0.1 (https://github.com/Zedtel-Software/Transfuse)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { throw ServerError(status: status, message: "MusicBrainz answered \(status).") }
        return data
    }
}
