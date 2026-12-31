import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A web radio station the user added by its stream link.
struct WebRadioStation: Codable, Hashable, Identifiable, Sendable {
    var id: String = UUID().uuidString
    var name: String
    /// As entered: a direct Icecast / SHOUTcast stream, an HLS .m3u8, or a .pls / .m3u playlist.
    var streamURL: URL
    var genre: String = ""
    var artwork: URL? = nil
    /// VPN exit on the Diffuse server to listen through (nil = directly).
    var exit: String? = nil
    var addedAt: Date = Date()
    /// Where a station list filed it ("terrestrial", "web", "cu"); added by hand, it has none.
    var kind: String? = nil
}

enum RadioError: LocalizedError, Equatable {
    case notALink
    case emptyPlaylist
    case exitUnavailable

    var errorDescription: String? {
        switch self {
        case .notALink: "That isn't a stream link. Paste the station's http(s) stream, .pls or .m3u address."
        case .emptyPlaylist: "The playlist has no stream in it."
        case .exitUnavailable: "This station is set to play through a VPN exit, but the Diffuse server isn't connected or no longer has that exit."
        }
    }
}

/// The sections stations are shown under, in order.
enum RadioSectionKind: String, CaseIterable, Identifiable {
    case terrestrial, web, cu
    var id: Self { self }
    var title: String {
        switch self {
        case .terrestrial: "Terrestrial"
        case .web: "Web"
        case .cu: "Cu!"
        }
    }
    /// Anything unmarked or unknown is a web station.
    init(_ value: String?) { self = value.flatMap(Self.init(rawValue:)) ?? .web }
}

/// A web station's art: the icon its own website offers.
enum StationArt {
    /// "stream.example.fm" is served by the site at "example.fm".
    static func website(for stream: URL) -> URL? {
        guard var host = stream.host?.lowercased(), host.contains(where: \.isLetter) else { return nil }
        var parts = host.split(separator: ".")
        while parts.count > 2, ["stream", "streams", "listen", "live", "radio", "ice", "icecast", "audio", "media", "www"]
                .contains(where: { parts[0].hasPrefix($0) }) { parts.removeFirst() }
        host = parts.joined(separator: ".")
        return URL(string: "https://\(host)/")
    }

    /// Image links in a page, best first: the touch icon, the sharing picture, then any icon.
    static func links(in html: String, page: URL) -> [URL] {
        func tags(_ name: String) -> [String] {
            guard let regex = try? NSRegularExpression(pattern: "<\(name)\\b[^>]*>", options: .caseInsensitive) else { return [] }
            return regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { Range($0.range, in: html).map { String(html[$0]) } }
        }
        func value(_ key: String, _ tag: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: "\\b\(key)\\s*=\\s*[\"']([^\"']*)[\"']", options: .caseInsensitive),
                  let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
                  let range = Range(match.range(at: 1), in: tag) else { return nil }
            return String(tag[range]).replacingOccurrences(of: "&amp;", with: "&")
        }
        let icons = tags("link").map { (rel: value("rel", $0)?.lowercased() ?? "", href: value("href", $0)) }
        let shared = tags("meta").filter { value("property", $0)?.lowercased() == "og:image" }.compactMap { value("content", $0) }
        let found = icons.filter { $0.rel.contains("apple-touch-icon") }.compactMap(\.href) + shared
            + icons.filter { $0.rel.split(separator: " ").contains("icon") }.compactMap(\.href)
            + ["/apple-touch-icon.png"]
        // UIImage can't draw SVG.
        return found.compactMap { URL(string: $0, relativeTo: page)?.absoluteURL }
            .filter { $0.scheme?.hasPrefix("http") == true && $0.pathExtension.lowercased() != "svg" }
    }

    static func isImage(_ data: Data) -> Bool {
        let head = [UInt8](data.prefix(4))
        return head.starts(with: [0x89, 0x50, 0x4E, 0x47]) || head.starts(with: [0xFF, 0xD8, 0xFF])
            || head.starts(with: [0x47, 0x49, 0x46]) || head.starts(with: [0, 0, 1, 0])
    }
}

/// Station links: playlists (.pls, .m3u) are read for their first stream; HLS and direct
/// streams play as they are.
enum RadioStreams {
    /// "[playlist] File1=… Title1=…" (case-insensitive keys, any order).
    static func parsePLS(_ text: String) -> [(url: URL, title: String?)] {
        var files: [Int: URL] = [:], titles: [Int: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            if key.hasPrefix("file"), let n = Int(key.dropFirst(4)), let url = httpURL(parts[1]) {
                files[n] = url
            } else if key.hasPrefix("title"), let n = Int(key.dropFirst(5)) {
                titles[n] = parts[1]
            }
        }
        return files.keys.sorted().map { (files[$0]!, titles[$0]) }
    }

    /// A station directory: a site's stations.json, with internet streams under "web" and "cu",
    /// and over-the-air frequencies heard through a receiver listed under "sites".
    static func parseDirectory(_ data: Data) -> [(name: String, genre: String, url: URL, kind: String)] {
        struct Directory: Decodable {
            struct Site: Decodable { var name: String?; var stream: String? }
            struct Entry: Decodable { var name: String; var genre: String?; var url: String?; var site: String?; var mhz: Double?; var mod: String? }
            var sites: [String: Site]?
            var terrestrial: [Entry]?
            var web: [Entry]?
            var cu: [Entry]?
        }
        guard let list = try? JSONDecoder().decode(Directory.self, from: data) else { return [] }
        var out: [(String, String, URL, String)] = []
        for (kind, entries) in [("web", list.web ?? []), ("cu", list.cu ?? [])] {
            for entry in entries {
                if let url = entry.url.flatMap(httpURL) { out.append((entry.name, entry.genre ?? "", url, kind)) }
            }
        }
        for entry in list.terrestrial ?? [] {
            guard let site = entry.site.flatMap({ list.sites?[$0] }), var stream = site.stream, let mhz = entry.mhz else { continue }
            while stream.hasSuffix("/") { stream.removeLast() }
            if let url = httpURL("\(stream)/tune?mhz=\(String(format: "%g", mhz))&mod=\(entry.mod ?? "wfm")") {
                out.append((entry.name, "\(site.name ?? "Over the air") · \(String(format: "%g", mhz))", url, "terrestrial"))
            }
        }
        return out
    }

    /// Plain or extended M3U: http lines, with #EXTINF titles.
    static func parseM3U(_ text: String) -> [(url: URL, title: String?)] {
        var out: [(URL, String?)] = []
        var title: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.uppercased().hasPrefix("#EXTINF") {
                title = line.split(separator: ",", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) }
            } else if !line.hasPrefix("#"), let url = httpURL(line) {
                out.append((url, title))
                title = nil
            }
        }
        return out
    }

    /// An HLS playlist (it has EXT-X tags), as opposed to a list of streams.
    static func isHLS(_ text: String) -> Bool {
        text.contains("#EXT-X-")
    }

    static func isPlaylistLink(_ url: URL, contentType: String? = nil) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "pls" || ext == "m3u" { return true }
        let type = contentType?.lowercased() ?? ""
        return type.contains("scpls") || ((type.contains("mpegurl") || type.contains("x-mpegurl")) && ext != "m3u8")
    }

    static func httpURL(_ string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }
}

/// The user's stations, saved per install. Foundation-only, so ios/Checks tests it on Linux.
@MainActor
@Observable
final class RadioLibrary {
    private(set) var stations: [WebRadioStation] = []

    /// Downloads a (small) playlist file; injected in tests.
    typealias Fetch = @Sendable (URL) async throws -> Data
    /// The server relay URL for an exit, nil when it can't be used now.
    @ObservationIgnored var relay: (@MainActor (URL, String) -> URL?)?
    /// Recognises URLs that already go through the relay (so they aren't wrapped twice).
    @ObservationIgnored var isRelayed: (URL) -> Bool = { $0.path.hasSuffix("/api/v1/relay") }

    private let defaults: UserDefaults
    private let fetch: Fetch
    private static let key = "WebRadioStations"
    private var searched: Set<URL> = []
    private var found: [URL: URL] = [:]

    init(defaults: UserDefaults = .standard, fetch: Fetch? = nil) {
        self.defaults = defaults
        self.fetch = fetch ?? Self.download
        if let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([WebRadioStation].self, from: data) {
            stations = saved
        }
    }

    /// Adds a station from what the user pasted; playlists are read now so a bad link fails
    /// here rather than on first play. A name comes from the playlist or the host when empty.
    @discardableResult
    func add(name: String, address: String, genre: String = "", exit: String? = nil) async throws -> WebRadioStation {
        guard let url = Self.link(from: address) else { throw RadioError.notALink }
        var station = WebRadioStation(name: name.trimmingCharacters(in: .whitespaces), streamURL: url, genre: genre, exit: exit)
        let resolved = try await resolve(station)
        if station.name.isEmpty { station.name = resolved.title ?? url.host ?? "Radio" }
        stations.append(station)
        save()
        return station
    }

    /// Adds every station a directory site lists. Nil when the address isn't one.
    func addDirectory(_ address: String) async -> Int? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard var url = RadioStreams.httpURL(text), url.host?.contains(".") == true else { return nil }
        if url.lastPathComponent != "stations.json" {
            guard url.path.isEmpty || url.path == "/" else { return nil }
            url = url.appending(path: "stations.json")
        }
        guard let data = try? await fetch(url) else { return nil }
        let found = RadioStreams.parseDirectory(data)
        guard !found.isEmpty else { return nil }
        for station in found { keep(name: station.name, genre: station.genre, url: station.url, kind: station.kind) }
        return found.count
    }

    /// Adds a station already known to be a stream, once.
    @discardableResult
    func keep(name: String, genre: String, url: URL, kind: String? = nil) -> WebRadioStation {
        if let i = stations.firstIndex(where: { $0.streamURL == url }) {
            if let kind, stations[i].kind != kind {
                stations[i].kind = kind
                save()
            }
            return stations[i]
        }
        let station = WebRadioStation(name: name, streamURL: url, genre: genre, kind: kind)
        stations.append(station)
        save()
        return station
    }

    /// Fills in missing art for web stations. Over-the-air ones have no website to ask.
    func findArtwork() async {
        for station in stations where station.artwork == nil && RadioSectionKind(station.kind) != .terrestrial {
            guard let site = StationArt.website(for: station.streamURL), !searched.contains(site) || found[site] != nil else { continue }
            // A routed station's website is asked through its exit, or not at all.
            guard let target = try? routed(site, exit: station.exit) else { continue }
            searched.insert(site)
            if found[site] == nil, let page = try? await fetch(target) {
                for link in StationArt.links(in: String(decoding: page, as: UTF8.self), page: site).prefix(5) {
                    if let via = try? routed(link, exit: station.exit), let data = try? await fetch(via), StationArt.isImage(data) {
                        found[site] = link
                        break
                    }
                }
            }
            if let art = found[site], let i = stations.firstIndex(where: { $0.id == station.id }) {
                stations[i].artwork = art
                save()
            }
        }
    }

    /// The station's picture, through its exit when it has one; nil if that can't be used now.
    func artworkURL(_ station: WebRadioStation) -> URL? {
        station.artwork.flatMap { try? routed($0, exit: station.exit) }
    }

    func update(_ station: WebRadioStation) {
        guard let i = stations.firstIndex(where: { $0.id == station.id }) else { return }
        stations[i] = station
        save()
    }

    func setExit(_ exit: String?, for station: WebRadioStation) {
        var changed = station
        changed.exit = exit
        update(changed)
    }

    func delete(_ station: WebRadioStation) {
        stations.removeAll { $0.id == station.id }
        save()
    }

    /// Moves stations in the list (drag to reorder).
    func move(from source: IndexSet, to destination: Int) {
        var list = stations
        let moving = source.sorted().map { list[$0] }
        for i in source.sorted(by: >) { list.remove(at: i) }
        let insertAt = destination - source.filter { $0 < destination }.count
        list.insert(contentsOf: moving, at: min(max(insertAt, 0), list.count))
        stations = list
        save()
    }

    struct Resolved: Equatable {
        /// What the player opens (through the relay when the station has an exit).
        var url: URL
        var title: String?
    }

    /// The URL to play now. Playlists are read through the station's exit too, and their
    /// streams play through it; a routed station never falls back to a direct connection.
    func resolve(_ station: WebRadioStation) async throws -> Resolved {
        try await resolve(station.streamURL, exit: station.exit, depth: 0)
    }

    private func resolve(_ url: URL, exit: String?, depth: Int) async throws -> Resolved {
        let target = try routed(url, exit: exit)
        guard RadioStreams.isPlaylistLink(url), depth < 3 else { return Resolved(url: target, title: nil) }
        let text = String(decoding: try await fetch(target), as: UTF8.self)
        if RadioStreams.isHLS(text) { return Resolved(url: target, title: nil) }
        let entries = text.lowercased().contains("[playlist]") ? RadioStreams.parsePLS(text) : RadioStreams.parseM3U(text)
        guard let first = entries.first else { throw RadioError.emptyPlaylist }
        // Through the relay, M3U entries come back already relayed; .pls entries don't.
        if isRelayed(first.url) { return Resolved(url: first.url, title: first.title) }
        let inner = try await resolve(first.url, exit: exit, depth: depth + 1)
        return Resolved(url: inner.url, title: first.title ?? inner.title) // the linked playlist names it best
    }

    private func routed(_ url: URL, exit: String?) throws -> URL {
        guard let exit else { return url }
        guard let relayed = relay?(url, exit) else { throw RadioError.exitUnavailable }
        return relayed
    }

    /// A stream link from pasted text (adds http:// when there's no scheme).
    nonisolated static func link(from address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") { text = "http://" + text }
        guard let url = RadioStreams.httpURL(text), url.host?.contains(".") == true || url.port != nil else { return nil }
        return url
    }

    private func save() {
        if let data = try? JSONEncoder().encode(stations) { defaults.set(data, forKey: Self.key) }
    }

    private nonisolated static func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Transfuse/0.1", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw PodcastError.http(status) }
        return data
    }
}
