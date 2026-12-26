import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A podcast from its RSS feed. The feed URL is its identity.
struct PodcastShow: Codable, Hashable, Identifiable, Sendable {
    var feedURL: URL
    var title: String
    var author: String = ""
    var summary: String = ""
    var artwork: URL? = nil
    var link: URL? = nil
    var categories: [String] = []
    /// itunes:type serial: episodes are meant to be heard in order (oldest first).
    var isSerial = false

    var id: String { feedURL.absoluteString }
}

/// One episode (an RSS item with an audio enclosure).
struct PodcastItem: Codable, Hashable, Identifiable, Sendable {
    /// The item's guid, else its enclosure URL.
    var id: String
    var feedURL: URL
    var title: String
    var summary: String = ""
    var published: Date? = nil
    var duration: TimeInterval? = nil
    var audioURL: URL
    var mimeType: String? = nil
    var artwork: URL? = nil
    var season: Int? = nil
    var episode: Int? = nil
    /// full, trailer or bonus.
    var episodeType: String? = nil
    /// Podcasting 2.0: a JSON chapters file and transcripts.
    var chaptersURL: URL? = nil
    var transcripts: [Transcript] = []

    struct Transcript: Codable, Hashable, Sendable {
        var url: URL
        var type: String
    }

    /// "S2 E14", "E112", or nil.
    var episodeLabel: String? {
        switch (season, episode) {
        case let (s?, e?): "S\(s) E\(e)"
        case let (nil, e?): "E\(e)"
        default: nil
        }
    }

    /// The transcript the player can read, preferring timed formats.
    var bestTranscript: Transcript? {
        let order = ["application/json", "text/vtt", "application/x-subrip", "application/srt", "text/srt"]
        return transcripts.min { (order.firstIndex(of: $0.type) ?? 99) < (order.firstIndex(of: $1.type) ?? 99) }
            .flatMap { order.contains($0.type) ? $0 : nil }
    }
}

enum PodcastError: LocalizedError, Equatable {
    case notAFeed
    case noEpisodes
    case http(Int)
    /// The show plays through a VPN exit the Transfuse Server can't provide right now.
    case exitUnavailable

    var errorDescription: String? {
        switch self {
        case .exitUnavailable: "This podcast is set to play through a VPN exit, but the Transfuse Server isn't connected or no longer has that exit."
        case .notAFeed: "That address isn't a podcast RSS feed."
        case .noEpisodes: "The feed has no playable episodes."
        case .http(let status): "The podcast server answered \(status)."
        }
    }
}

/// RSS 2.0 with the iTunes, content and Podcasting 2.0 namespaces.
struct PodcastFeed: Sendable {
    var show: PodcastShow
    var episodes: [PodcastItem]

    static func parse(_ data: Data, feedURL: URL) throws -> PodcastFeed {
        let delegate = FeedParser(feedURL: feedURL)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() || delegate.sawChannel, delegate.sawChannel else { throw PodcastError.notAFeed }
        var show = delegate.show
        if show.title.isEmpty { show.title = feedURL.host ?? "Podcast" }
        let episodes = delegate.episodes.map { item -> PodcastItem in
            var item = item
            if item.artwork == nil { item.artwork = show.artwork }
            return item
        }
        return PodcastFeed(show: show, episodes: episodes)
    }
}

private enum Namespace {
    static let itunes = "http://www.itunes.com/dtds/podcast-1.0.dtd"
    static let content = "http://purl.org/rss/1.0/modules/content/"
    static let podcast = "https://podcastindex.org/namespace/1.0"

    static func matches(_ uri: String?, _ namespace: String) -> Bool {
        guard let uri = uri?.lowercased() else { return false }
        // Feeds vary in case and http/https.
        let strip = { (s: String) in s.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "") }
        return strip(uri) == strip(namespace.lowercased())
    }
}

private final class FeedParser: NSObject, XMLParserDelegate {
    let feedURL: URL
    var show: PodcastShow
    var episodes: [PodcastItem] = []
    var sawChannel = false

    private var text = ""
    private var inItem = false
    private var inImage = false
    private var depthInCategory = 0
    private var item: [String: String] = [:]
    private var enclosure: (url: URL, type: String?)?
    private var itemImage: URL?
    private var itemChapters: URL?
    private var itemTranscripts: [PodcastItem.Transcript] = []

    init(feedURL: URL) {
        self.feedURL = feedURL
        show = PodcastShow(feedURL: feedURL, title: "")
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        text = ""
        let itunes = Namespace.matches(namespaceURI, Namespace.itunes)
        let podcast = Namespace.matches(namespaceURI, Namespace.podcast)
        switch name {
        case "channel" where namespaceURI?.isEmpty ?? true: sawChannel = true
        case "item" where namespaceURI?.isEmpty ?? true:
            inItem = true
            item = [:]
            enclosure = nil
            itemImage = nil
            itemChapters = nil
            itemTranscripts = []
        case "image" where namespaceURI?.isEmpty ?? true && !inItem: inImage = true
        case "image" where itunes:
            if let href = attributes["href"].flatMap(Self.url) {
                if inItem { itemImage = href } else { show.artwork = href }
            }
        case "category" where itunes:
            if !inItem, depthInCategory == 0, let category = attributes["text"], !show.categories.contains(category) {
                show.categories.append(category)
            }
            depthInCategory += 1
        case "enclosure" where inItem:
            if let url = attributes["url"].flatMap(Self.url) { enclosure = (url, attributes["type"]) }
        case "chapters" where podcast && inItem:
            itemChapters = attributes["url"].flatMap(Self.url)
        case "transcript" where podcast && inItem:
            if let url = attributes["url"].flatMap(Self.url) {
                itemTranscripts.append(.init(url: url, type: attributes["type"]?.lowercased() ?? ""))
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = namespaceURI?.isEmpty ?? true
        let itunes = Namespace.matches(namespaceURI, Namespace.itunes)
        let content = Namespace.matches(namespaceURI, Namespace.content)
        if name == "category" && itunes { depthInCategory = max(depthInCategory - 1, 0) }
        if inItem {
            switch name {
            case "item" where plain: finishItem()
            case "title" where plain: item["title"] = value
            case "title" where itunes: item["itunesTitle"] = value
            case "guid" where plain: item["guid"] = value
            case "pubDate" where plain: item["pubDate"] = value
            case "description" where plain: item["description"] = value
            case "summary" where itunes: item["summary"] = value
            case "encoded" where content: item["encoded"] = value
            case "duration" where itunes: item["duration"] = value
            case "season" where itunes: item["season"] = value
            case "episode" where itunes: item["episode"] = value
            case "episodeType" where itunes: item["episodeType"] = value
            default: break
            }
        } else if inImage {
            if name == "url" && plain, show.artwork == nil { show.artwork = Self.url(value) }
            if name == "image" && plain { inImage = false }
        } else {
            switch name {
            case "title" where plain: if show.title.isEmpty { show.title = value }
            case "description" where plain: if show.summary.isEmpty { show.summary = PodcastText.plain(value) }
            case "summary" where itunes: if show.summary.isEmpty { show.summary = PodcastText.plain(value) }
            case "author" where itunes: show.author = value
            case "link" where plain: if show.link == nil { show.link = Self.url(value) }
            case "type" where itunes: show.isSerial = value.lowercased() == "serial"
            default: break
            }
        }
        text = ""
    }

    private func finishItem() {
        inItem = false
        guard let enclosure else { return } // no audio, not an episode
        let title = item["title"].flatMap { $0.isEmpty ? nil : $0 } ?? item["itunesTitle"] ?? "Episode"
        let notes = item["encoded"] ?? item["description"] ?? item["summary"] ?? ""
        episodes.append(PodcastItem(
            id: item["guid"].flatMap { $0.isEmpty ? nil : $0 } ?? enclosure.url.absoluteString,
            feedURL: feedURL,
            title: title,
            summary: PodcastText.plain(notes),
            published: item["pubDate"].flatMap(PodcastText.date),
            duration: item["duration"].flatMap(PodcastText.duration),
            audioURL: enclosure.url,
            mimeType: enclosure.type,
            artwork: itemImage,
            season: item["season"].flatMap { Int($0) },
            episode: item["episode"].flatMap { Int($0) },
            episodeType: item["episodeType"]?.lowercased(),
            chaptersURL: itemChapters,
            transcripts: itemTranscripts
        ))
    }

    static func url(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) ?? URL(string: trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }
}

/// Text helpers for feeds: RFC 822 dates, itunes:duration, show notes as plain text.
enum PodcastText {
    private static let dateFormats = [
        "EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm:ss zzz",
        "dd MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm Z", "EEE, dd MMM yyyy HH:mm zzz",
        "EEE, dd MMM yyyy", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
    ]

    private static let formatters: [DateFormatter] = dateFormats.map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    static func date(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        for formatter in formatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    /// "1:02:03", "62:03", "3723" or "3723.5" seconds.
    static func duration(_ string: String) -> TimeInterval? {
        let parts = string.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        let seconds = parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        return seconds > 0 ? seconds : nil
    }

    /// Show notes without HTML: paragraphs and line breaks kept, entities decoded.
    static func plain(_ html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html.trimmingCharacters(in: .whitespacesAndNewlines) }
        var text = html
        for pattern in ["<br\\s*/?>", "</p>", "</li>", "</h[1-6]>"] {
            text = text.replacingOccurrences(of: pattern, with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "<li[^>]*>", with: "• ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: " *\\n *", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&nbsp;": " ",
                     "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…"]
        var result = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let tail = rest[amp...]
            if let semi = tail.prefix(10).firstIndex(of: ";") {
                let entity = String(tail[...semi])
                if let value = named[entity] {
                    result += value
                    rest = tail[tail.index(after: semi)...]
                    continue
                }
                let body = entity.dropFirst(2).dropLast()
                if entity.hasPrefix("&#"),
                   let code = body.lowercased().hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body),
                   let scalar = Unicode.Scalar(code) {
                    result.unicodeScalars.append(scalar)
                    rest = tail[tail.index(after: semi)...]
                    continue
                }
            }
            result += "&"
            rest = tail.dropFirst()
        }
        return result + rest
    }
}

// MARK: - Podcasting 2.0 chapters and transcripts

/// A JSON chapters file (podcast:chapters, application/json+chapters).
struct PodcastChapters: Decodable, Sendable {
    struct Chapter: Decodable, Hashable, Sendable {
        var startTime: TimeInterval
        var title: String?
        var img: String?
        var url: String?
        /// false: a silent marker that apps shouldn't list.
        var toc: Bool?
    }
    var chapters: [Chapter]

    /// The listed chapters in time order.
    var visible: [Chapter] { chapters.filter { $0.toc != false }.sorted { $0.startTime < $1.startTime } }
}

/// A transcript line with its time (and speaker when the format has one).
struct TranscriptCue: Hashable, Sendable {
    var start: TimeInterval
    var speaker: String?
    var text: String
}

enum PodcastTranscript {
    /// Parses a Podcasting 2.0 JSON transcript, WebVTT or SRT into cues, merging a speaker's
    /// consecutive short cues into one line.
    static func parse(_ data: Data, type: String) -> [TranscriptCue] {
        let cues: [TranscriptCue]
        if type.contains("json") {
            cues = json(data)
        } else {
            cues = timedText(String(decoding: data, as: UTF8.self))
        }
        return merge(cues)
    }

    private struct JSONTranscript: Decodable {
        struct Segment: Decodable {
            var speaker: String?
            var startTime: TimeInterval
            var body: String
        }
        var segments: [Segment]
    }

    private static func json(_ data: Data) -> [TranscriptCue] {
        guard let decoded = try? JSONDecoder().decode(JSONTranscript.self, from: data) else { return [] }
        return decoded.segments.map { TranscriptCue(start: $0.startTime, speaker: $0.speaker, text: $0.body) }
    }

    /// SRT and WebVTT: blocks of "start --> end" plus text; VTT voices as <v Speaker>.
    private static func timedText(_ text: String) -> [TranscriptCue] {
        var cues: [TranscriptCue] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }),
                  let start = timestamp(lines[timing].components(separatedBy: "-->")[0]) else { continue }
            var body = lines[(timing + 1)...].joined(separator: " ")
            var speaker: String?
            if let voice = body.range(of: "<v(\\.[^ >]*)? ([^>]+)>", options: .regularExpression) {
                speaker = String(body[voice]).replacingOccurrences(of: "<v(\\.[^ >]*)? ", with: "", options: .regularExpression)
                    .replacingOccurrences(of: ">", with: "")
            } else if let colon = body.firstIndex(of: ":"), body.distance(from: body.startIndex, to: colon) < 24,
                      body[..<colon].allSatisfy({ $0.isLetter || $0 == " " || $0 == "." }), body[..<colon].first?.isUppercase == true {
                // "HOST: Hello" style SRT speakers.
                speaker = String(body[..<colon])
                body = String(body[body.index(after: colon)...])
            }
            body = body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { cues.append(TranscriptCue(start: start, speaker: speaker, text: body)) }
        }
        return cues
    }

    /// "01:02:03,500", "02:03.5", "00:00:01.000".
    static func timestamp(_ string: String) -> TimeInterval? {
        let cleaned = string.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: " ").first ?? ""
        let parts = cleaned.split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// Joins a speaker's consecutive cues until a line passes ~240 characters.
    private static func merge(_ cues: [TranscriptCue]) -> [TranscriptCue] {
        var merged: [TranscriptCue] = []
        for cue in cues {
            if var last = merged.last, last.speaker == cue.speaker, last.text.count < 240 {
                last.text += " " + cue.text
                merged[merged.count - 1] = last
            } else {
                merged.append(cue)
            }
        }
        return merged
    }
}

// MARK: - Directory (Apple Podcasts)

/// A show from Apple's iTunes Search API.
struct PodcastSearchResult: Decodable, Hashable, Identifiable, Sendable {
    var collectionId: Int
    var collectionName: String
    var artistName: String?
    var feedUrl: URL?
    var artworkUrl600: URL?
    var artworkUrl100: URL?
    var primaryGenreName: String?
    var trackCount: Int?

    var id: Int { collectionId }
    /// Search results can lack the 600 px art.
    var artwork: URL? { artworkUrl600 ?? artworkUrl100 }
}

/// Apple's public, keyless podcast directory: iTunes Search (≈20 requests a minute) and the
/// top-podcasts chart, whose entries are resolved to feeds with a lookup.
struct PodcastDirectory: Sendable {
    var country: String
    var session: URLSession = .shared

    init(country: String? = nil, session: URLSession = .shared) {
        self.country = (country ?? Locale.current.region?.identifier ?? "US").lowercased()
        self.session = session
    }

    private struct SearchResponse: Decodable { var results: [PodcastSearchResult] }

    func search(_ term: String, limit: Int = 30) async throws -> [PodcastSearchResult] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term), URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"), URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: country),
        ]
        return try Self.decodeResults(try await fetch(components.url!))
    }

    /// Shows by Apple Podcasts id (comma-separated in one request).
    func lookup(ids: [String]) async throws -> [PodcastSearchResult] {
        guard !ids.isEmpty else { return [] }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "id", value: ids.joined(separator: ",")),
                                 URLQueryItem(name: "entity", value: "podcast"), URLQueryItem(name: "country", value: country)]
        let results = try Self.decodeResults(try await fetch(components.url!))
        // Keep the chart's order.
        return ids.compactMap { id in results.first { String($0.collectionId) == id } }
    }

    /// The country's top podcasts, with feeds.
    func top(limit: Int = 25) async throws -> [PodcastSearchResult] {
        let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(country)/podcasts/top/\(limit)/podcasts.json")!
        let ids = Self.decodeChartIDs(try await fetch(url))
        return try await lookup(ids: ids)
    }

    static func decodeResults(_ data: Data) throws -> [PodcastSearchResult] {
        // Results without a feed (some Apple-only shows) can't be followed.
        try JSONDecoder().decode(SearchResponse.self, from: data).results.filter { $0.feedUrl != nil }
    }

    /// The chart's show ids: {"feed": {"results": [{"id": "…"}]}}.
    static func decodeChartIDs(_ data: Data) -> [String] {
        struct Chart: Decodable {
            struct Feed: Decodable { var results: [Entry]? }
            struct Entry: Decodable { var id: String? }
            var feed: Feed?
        }
        return ((try? JSONDecoder().decode(Chart.self, from: data))?.feed?.results ?? []).compactMap(\.id)
    }

    private func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw PodcastError.http(status) }
        return data
    }
}
