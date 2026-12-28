import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Song titles as Icecast and SHOUTcast send them: a text block every `icy-metaint` bytes.
enum ICY {
    static func title(in block: String) -> String? {
        guard let start = block.range(of: "StreamTitle='"),
              let end = block.range(of: "';", range: start.upperBound..<block.endIndex) else { return nil }
        let title = block[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    /// Reads just far enough into the stream for its first title.
    static func currentTitle(of url: URL) async -> String? {
        #if canImport(FoundationNetworking)
        return nil
        #else
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("1", forHTTPHeaderField: "Icy-MetaData")
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else { return nil }
        defer { bytes.task.cancel() }
        guard let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "icy-metaint"),
              let interval = Int(header), interval > 0, interval <= 1 << 18 else { return nil }
        var skipped = 0, length: Int?
        var block: [UInt8] = []
        do {
            for try await byte in bytes {
                if skipped < interval {
                    skipped += 1
                } else if length == nil {
                    length = Int(byte) * 16
                    if length == 0 { return nil }
                } else {
                    block.append(byte)
                    if block.count == length { break }
                }
            }
        } catch {
            return nil
        }
        return title(in: String(decoding: block, as: UTF8.self))
        #endif
    }
}

/// Plain lyrics from LRCLIB for a station's "Artist - Title".
enum RadioLyrics {
    static func query(for song: String) -> (artist: String, title: String)? {
        let parts = song.components(separatedBy: " - ")
        guard parts.count >= 2 else { return nil }
        let title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
        let artist = parts[0].trimmingCharacters(in: .whitespaces)
        return artist.isEmpty || title.isEmpty ? nil : (artist, title)
    }

    /// Timed lyrics for a library song whose Jellyfin has none. The length picks the recording,
    /// so the timing fits.
    static func synced(artist: String, title: String, duration: TimeInterval) async -> JellyfinLyrics? {
        struct Match: Decodable { var syncedLyrics: String?; var duration: Double? }
        guard duration > 0, var parts = URLComponents(string: "https://lrclib.net/api/search") else { return nil }
        parts.queryItems = [URLQueryItem(name: "artist_name", value: artist), URLQueryItem(name: "track_name", value: title)]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Transfuse/0.1 (https://github.com/Zedtel-Software/Transfuse)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let matches = try? JSONDecoder().decode([Match].self, from: data) else { return nil }
        let timed = matches.filter { !($0.syncedLyrics ?? "").isEmpty && abs(($0.duration ?? 0) - duration) <= 3 }
        guard let best = timed.min(by: { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }) else { return nil }
        let lines = parse(best.syncedLyrics ?? "")
        return lines.isEmpty ? nil : JellyfinLyrics(lyrics: lines)
    }

    /// LRC lines: "[01:02.50] words".
    static func parse(_ lrc: String) -> [JellyfinLyrics.Line] {
        lrc.components(separatedBy: "\n").compactMap { line in
            guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
            let stamp = line[line.index(after: line.startIndex)..<end].split(separator: ":")
            guard stamp.count == 2, let minutes = Double(stamp[0]), let seconds = Double(stamp[1]) else { return nil }
            return JellyfinLyrics.Line(text: line[line.index(after: end)...].trimmingCharacters(in: .whitespaces),
                                       start: Int64((minutes * 60 + seconds) * 10_000_000))
        }
    }

    static func lines(for song: String) async -> [String] {
        struct Match: Decodable { var plainLyrics: String? }
        guard let query = query(for: song), var parts = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        parts.queryItems = [URLQueryItem(name: "artist_name", value: query.artist), URLQueryItem(name: "track_name", value: query.title)]
        guard let url = parts.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Transfuse/0.1 (https://github.com/Zedtel-Software/Transfuse)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let matches = try? JSONDecoder().decode([Match].self, from: data),
              let text = matches.lazy.compactMap(\.plainLyrics).first(where: { !$0.isEmpty }) else { return [] }
        return text.components(separatedBy: "\n")
    }
}
