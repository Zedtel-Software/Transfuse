import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif
import Observation

/// A channel from an M3U playlist.
struct IPTVEntry: Sendable, Hashable {
    var id: String
    var number: String
    var name: String
    var group: String?
    var logo: URL?
    var stream: URL
    /// Matches the guide's channel id.
    var guideID: String?
}

/// A programme from an XMLTV guide.
struct IPTVProgramme: Sendable, Hashable {
    var channel: String
    var start: Date
    var stop: Date
    var title: String
    var subtitle: String?
    var summary: String?
    var category: String?
    var icon: URL? = nil
}

enum M3U {
    /// The channels, and the guide address the playlist names (`url-tvg`), if any.
    static func parse(_ text: String, base: URL) -> (channels: [IPTVEntry], guide: URL?) {
        var channels: [IPTVEntry] = []
        var guide: URL?
        var pending: (attributes: [String: String], name: String)?
        var seen: [String: Int] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTM3U") {
                let header = attributes(line)
                if let address = header["url-tvg"] ?? header["x-tvg-url"] { guide = URL(string: address, relativeTo: base)?.absoluteURL }
            } else if line.hasPrefix("#EXTINF") {
                // The name follows the first comma outside quotes.
                var quoted = false
                let comma = line.indices.first { i in
                    if line[i] == "\"" { quoted.toggle() }
                    return line[i] == "," && !quoted
                }
                let head = comma.map { String(line[..<$0]) } ?? line
                let name = comma.map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
                pending = (attributes(head), name)
            } else if !line.isEmpty, !line.hasPrefix("#"), let entry = pending {
                pending = nil
                guard let address = URL(string: line, relativeTo: base)?.absoluteURL else { continue }
                let stream = playable(address)
                let tvg = entry.attributes["tvg-id"].flatMap { $0.isEmpty ? nil : $0 }
                let name = entry.name.isEmpty ? entry.attributes["tvg-name"] ?? stream.lastPathComponent : entry.name
                var id = tvg ?? name
                seen[id, default: 0] += 1
                if seen[id]! > 1 { id += "#\(seen[id]!)" }
                channels.append(IPTVEntry(
                    id: id, number: entry.attributes["tvg-chno"] ?? entry.attributes["channel-number"] ?? "", name: name,
                    group: entry.attributes["group-title"],
                    logo: entry.attributes["tvg-logo"].flatMap { URL(string: $0, relativeTo: base)?.absoluteURL },
                    stream: stream, guideID: tvg))
            }
        }
        return (channels, guide)
    }

    /// Apple's player needs HLS. ErsatzTV lists raw MPEG-TS by default but serves the same
    /// channel as HLS when asked for its segmenter.
    static func playable(_ url: URL) -> URL {
        guard url.pathExtension == "ts", url.path.contains("/iptv/channel/"),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.path = String(parts.path.dropLast(2)) + "m3u8"
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "mode" } + [URLQueryItem(name: "mode", value: "segmenter")]
        return parts.url ?? url
    }

    /// `key="value"` pairs.
    private static func attributes(_ line: String) -> [String: String] {
        var result: [String: String] = [:]
        let parts = line.components(separatedBy: "\"")
        var i = 0
        while i + 1 < parts.count {
            let before = parts[i].trimmingCharacters(in: .whitespaces)
            if before.hasSuffix("="), let key = before.dropLast().split(separator: " ").last {
                result[key.lowercased()] = parts[i + 1]
            }
            i += 2
        }
        return result
    }
}

/// Streaming XMLTV reader that keeps only the programmes overlapping `window`.
final class XMLTVParser: NSObject, XMLParserDelegate {
    private let window: DateInterval
    private var programmes: [IPTVProgramme] = []
    private var current: IPTVProgramme?
    private var text = ""

    private init(window: DateInterval) { self.window = window }

    static func parse(_ data: Data, window: DateInterval) throws -> [IPTVProgramme] {
        let reader = XMLTVParser(window: window)
        let parser = XMLParser(data: try gunzipped(data))
        parser.delegate = reader
        guard parser.parse() || !reader.programmes.isEmpty else {
            throw parser.parserError ?? ServerError(status: 0, message: "That isn't an XMLTV guide.")
        }
        return reader.programmes
    }

    /// Guides are often served as `.xml.gz`.
    static func gunzipped(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b else { return data }
        let flags = bytes[3]
        var start = 10
        if flags & 4 != 0 { start += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag: UInt8 in [8, 16] where flags & flag != 0 {
            while start < bytes.count, bytes[start] != 0 { start += 1 }
            start += 1
        }
        if flags & 2 != 0 { start += 2 }
        let size = bytes.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard start < bytes.count - 8, size < 300_000_000 else { throw ServerError(status: 0, message: "The guide is too large or damaged.") }
        return Data(try Inflate.inflate(Array(bytes[start..<(bytes.count - 8)]), expectedSize: size))
    }

    /// "20261227130000 -0500"; without an offset the time is UTC.
    static func date(_ value: String) -> Date? {
        let parts = value.split(separator: " ")
        guard let stamp = parts.first, stamp.count >= 12, stamp.allSatisfy(\.isNumber) else { return nil }
        let digits = stamp.compactMap(\.wholeNumberValue)
        func number(_ from: Int, _ count: Int) -> Int {
            digits.count >= from + count ? digits[from..<(from + count)].reduce(0) { $0 * 10 + $1 } : 0
        }
        var offset = 0
        if parts.count > 1, let zone = Int(parts[1]) { offset = (zone / 100) * 3600 + (zone % 100) * 60 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: number(0, 4), month: number(4, 2), day: number(6, 2),
                                        hour: number(8, 2), minute: number(10, 2), second: number(12, 2))
        return calendar.date(from: components)?.addingTimeInterval(TimeInterval(-offset))
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        text = ""
        if name == "icon", current != nil, current?.icon == nil { current?.icon = attributes["src"].flatMap { URL(string: $0) } }
        guard name == "programme", let channel = attributes["channel"],
              let start = attributes["start"].flatMap(Self.date), let stop = attributes["stop"].flatMap(Self.date),
              stop > window.start, start < window.end else { return }
        current = IPTVProgramme(channel: channel, start: start, stop: stop, title: "")
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if current != nil { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard current != nil else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        switch name {
        case "title" where current!.title.isEmpty: current!.title = value
        case "sub-title" where current!.subtitle == nil: current!.subtitle = value
        case "desc" where current!.summary == nil: current!.summary = value
        case "category" where current!.category == nil: current!.category = value
        case "programme":
            programmes.append(current!)
            current = nil
        default: break
        }
    }
}

/// Live TV straight from an M3U playlist and an XMLTV guide, with no server in between.
@MainActor
@Observable
final class IPTVSource {
    private(set) var playlistAddress = UserDefaults.standard.string(forKey: "iptvPlaylist") ?? ""
    private(set) var guideAddress = UserDefaults.standard.string(forKey: "iptvGuide") ?? ""
    private(set) var channels: [IPTVEntry] = []
    private(set) var programmes: [String: [IPTVProgramme]] = [:]
    private(set) var loading = false
    private(set) var failure: String?
    private(set) var loadedAt: Date?
    /// The channels laid out for the Live TV screens (see `rebuildLineup`).
    var lineup: [Channel] = []
    var lineupTimes: [String] = []

    var isConfigured: Bool { !playlistAddress.isEmpty }

    var summary: String {
        if loading { return "Loading…" }
        if let failure { return failure }
        let listed = channels.count { programmes[$0.guideID ?? ""] != nil }
        return "\(channels.count) channels · guide for \(listed)"
    }

    func configure(playlist: String, guide: String) async {
        playlistAddress = playlist.trimmingCharacters(in: .whitespacesAndNewlines)
        guideAddress = guide.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(playlistAddress, forKey: "iptvPlaylist")
        UserDefaults.standard.set(guideAddress, forKey: "iptvGuide")
        // A load of the old address may be running, and the new one would be skipped.
        while loading { try? await Task.sleep(for: .milliseconds(200)) }
        channels = []
        programmes = [:]
        loadedAt = nil
        await refresh()
    }

    func refresh() async {
        guard isConfigured, !loading else { return }
        loading = true
        defer { loading = false }
        failure = nil
        // What's being loaded: thrown away if the addresses change meanwhile.
        let asked = (playlistAddress, guideAddress)
        var changed: Bool { asked != (playlistAddress, guideAddress) }
        do {
            guard let url = URL(string: playlistAddress), url.scheme != nil else {
                throw ServerError(status: 0, message: "The playlist address needs to start with http:// or https://.")
            }
            let playlist = M3U.parse(String(decoding: try await Self.fetch(url), as: UTF8.self), base: url)
            guard !playlist.channels.isEmpty else { throw ServerError(status: 0, message: "No channels in that playlist.") }
            if changed { return }
            channels = playlist.channels
            // The playlist still works when the guide doesn't.
            if let guide = URL(string: guideAddress).flatMap({ $0.scheme == nil ? nil : $0 }) ?? playlist.guide {
                do {
                    let data = try await Self.fetch(guide)
                    let now = Date()
                    let window = DateInterval(start: now.addingTimeInterval(-3 * 3600), end: now.addingTimeInterval(12 * 3600))
                    let list = try await Task.detached { try XMLTVParser.parse(data, window: window) }.value
                    if changed { return }
                    programmes = Dictionary(grouping: list, by: \.channel)
                } catch {
                    failure = "Guide didn't load: \(error.localizedDescription)"
                }
            }
            loadedAt = Date()
        } catch {
            failure = error.localizedDescription
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else { throw ServerError(status: status, message: "\(url.host() ?? "The server") answered \(status).") }
        return data
    }
}
