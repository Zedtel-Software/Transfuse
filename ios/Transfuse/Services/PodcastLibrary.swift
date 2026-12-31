import Foundation
import Observation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Followed podcasts and where you are in them: subscriptions and resume points in UserDefaults,
/// each feed's episodes cached as JSON in `directory`. Foundation-only, so ios/Checks tests it on
/// Linux.
@MainActor
@Observable
final class PodcastLibrary {
    private(set) var shows: [PodcastShow] = []
    private(set) var episodesByFeed: [String: [PodcastItem]] = [:]
    private(set) var isRefreshing = false
    /// Feeds that failed on the last refresh, by show id.
    private(set) var failures: [String: String] = [:]
    /// Seconds into an episode, by episode id.
    private(set) var progress: [String: TimeInterval] = [:]
    private(set) var played: Set<String> = []
    /// VPN exit per show (show id → exit id) for geo-restricted feeds and audio.
    private(set) var routes: [String: String] = [:]
    /// Turns a URL into the server relay URL for an exit; nil when the exit can't be used right
    /// now (then routed shows fail rather than load without the VPN).
    @ObservationIgnored var relay: (@MainActor (URL, String) -> URL?)?

    /// Downloads a feed (injected in tests).
    typealias Fetch = @Sendable (URL) async throws -> Data

    private let defaults: UserDefaults
    private let directory: URL
    private let fetch: Fetch
    private enum Key {
        static let shows = "PodcastShows", progress = "PodcastProgress", played = "PodcastPlayed", routes = "PodcastRoutes"
    }

    init(defaults: UserDefaults = .standard, directory: URL? = nil, fetch: Fetch? = nil) {
        self.defaults = defaults
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Podcasts", isDirectory: true)
        self.fetch = fetch ?? Self.download
        if let data = defaults.data(forKey: Key.shows), let saved = try? JSONDecoder().decode([PodcastShow].self, from: data) {
            shows = saved
        }
        progress = (defaults.dictionary(forKey: Key.progress) as? [String: Double]) ?? [:]
        played = Set(defaults.stringArray(forKey: Key.played) ?? [])
        routes = (defaults.dictionary(forKey: Key.routes) as? [String: String]) ?? [:]
        for show in shows { episodesByFeed[show.id] = loadCache(show) }
    }

    // MARK: Shows from a sync server

    /// Shows whose episodes come from the server, so their feeds aren't read.
    private var managed: Set<String> {
        get { Set(defaults.stringArray(forKey: "PodcastManaged") ?? []) }
        set { defaults.set(Array(newValue), forKey: "PodcastManaged") }
    }

    func adopt(_ show: PodcastShow, episodes: [PodcastItem]) {
        // Keep the ids positions are saved under, and what the server doesn't carry.
        let known = Dictionary((episodesByFeed[show.id] ?? []).map { ($0.audioURL, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = episodes.map { item -> PodcastItem in
            guard let old = known[item.audioURL] else { return item }
            var item = item
            item.id = old.id
            item.chaptersURL = old.chaptersURL
            item.transcripts = old.transcripts
            return item
        }
        if let index = shows.firstIndex(where: { $0.id == show.id }) { shows[index] = show } else { shows.append(show) }
        managed.insert(show.id)
        failures[show.id] = nil
        store(merged, for: show)
        saveShows()
    }

    /// Back to reading the feeds ourselves.
    func releaseManaged() {
        managed = []
        dismissed = []
    }

    /// Shows unfollowed here that the sync server still lists: they stay away.
    private var dismissed: Set<String> {
        get { Set(defaults.stringArray(forKey: "PodcastDismissed") ?? []) }
        set { defaults.set(Array(newValue), forKey: "PodcastDismissed") }
    }

    func isDismissed(_ feedURL: URL) -> Bool { dismissed.contains(feedURL.absoluteString) }

    /// Removes shows that came from the sync server and aren't on it any more.
    func dropManaged(notIn feeds: Set<String>) {
        for show in shows where managed.contains(show.id) && !feeds.contains(show.feedURL.absoluteString) {
            remove(show)
        }
    }

    // MARK: Following

    func isFollowing(_ feedURL: URL) -> Bool { shows.contains { $0.feedURL == feedURL } }

    /// Reads a feed without following it (search previews).
    func preview(_ feedURL: URL) async throws -> PodcastFeed {
        let feed = try PodcastFeed.parse(try await fetch(feedURL), feedURL: feedURL)
        guard !feed.episodes.isEmpty else { throw PodcastError.noEpisodes }
        return feed
    }

    /// Follows the feed at `address` ("https://…/feed.xml", "feeds.example.com/show"): checks it
    /// is a podcast first.
    @discardableResult
    func follow(address: String) async throws -> PodcastShow {
        guard let url = Self.feedURL(from: address) else { throw PodcastError.notAFeed }
        return try await follow(try await preview(url))
    }

    @discardableResult
    func follow(_ feed: PodcastFeed) async throws -> PodcastShow {
        if let index = shows.firstIndex(where: { $0.feedURL == feed.show.feedURL }) {
            shows[index] = feed.show
        } else {
            shows.append(feed.show)
        }
        dismissed.remove(feed.show.feedURL.absoluteString)
        store(feed.episodes, for: feed.show)
        saveShows()
        return feed.show
    }

    func unfollow(_ show: PodcastShow) {
        if managed.contains(show.id) { dismissed.insert(show.feedURL.absoluteString) }
        remove(show)
    }

    private func remove(_ show: PodcastShow) {
        managed.remove(show.id)
        shows.removeAll { $0.id == show.id }
        episodesByFeed[show.id] = nil
        failures[show.id] = nil
        try? FileManager.default.removeItem(at: cacheURL(show))
        saveShows()
    }

    /// Re-reads every followed feed. A feed that fails keeps its cached episodes.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let fromServer = managed
        for show in shows where !fromServer.contains(show.id) {
            do {
                let feed = try PodcastFeed.parse(try await fetch(try routed(show.feedURL, for: show)), feedURL: show.feedURL)
                if let index = shows.firstIndex(where: { $0.id == show.id }) { shows[index] = feed.show }
                store(feed.episodes, for: feed.show)
                failures[show.id] = nil
            } catch {
                failures[show.id] = error.localizedDescription
            }
        }
        saveShows()
    }

    // MARK: Routing

    func route(for show: PodcastShow) -> String? { routes[show.id] }

    func route(for episode: PodcastItem) -> String? { routes[episode.feedURL.absoluteString] }

    /// Sends a show's feed and audio through a VPN exit (nil = directly).
    func setRoute(_ exit: String?, for show: PodcastShow) {
        routes[show.id] = exit
        defaults.set(routes, forKey: Key.routes)
    }

    /// `url` as it should be fetched for `show`: through its exit when it has one.
    func routed(_ url: URL, for show: PodcastShow) throws -> URL {
        try routed(url, exit: routes[show.id])
    }

    /// The audio URL to play for an episode.
    func playbackURL(_ episode: PodcastItem) throws -> URL {
        try routed(episode.audioURL, exit: route(for: episode))
    }

    private func routed(_ url: URL, exit: String?) throws -> URL {
        guard let exit else { return url }
        guard let relayed = relay?(url, exit) else { throw PodcastError.exitUnavailable }
        return relayed
    }

    // MARK: Episodes

    func episodes(of show: PodcastShow) -> [PodcastItem] { episodesByFeed[show.id] ?? [] }

    func show(for episode: PodcastItem) -> PodcastShow? { shows.first { $0.feedURL == episode.feedURL } }

    /// New episodes across everything you follow, newest first.
    func latest(limit: Int = 40) -> [PodcastItem] {
        Array(episodesByFeed.values.joined().sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }.prefix(limit))
    }

    /// Started and not finished, most recent shows' order.
    var inProgress: [PodcastItem] {
        latest(limit: 500).filter { (progress[$0.id] ?? 0) > 0 && !played.contains($0.id) }
    }

    func isPlayed(_ episode: PodcastItem) -> Bool { played.contains(episode.id) }

    /// Where to resume (0 when played or never started).
    func resumePosition(_ episode: PodcastItem) -> TimeInterval {
        played.contains(episode.id) ? 0 : progress[episode.id] ?? 0
    }

    /// 0…1 for progress bars.
    func fraction(_ episode: PodcastItem) -> Double {
        guard let duration = episode.duration, duration > 0 else { return 0 }
        return min(resumePosition(episode) / duration, 1)
    }

    /// Saves the listening position; within 30 s (or 2%) of the end counts as played.
    func saveProgress(_ episode: PodcastItem, position: TimeInterval, duration: TimeInterval?) {
        let length = duration ?? episode.duration ?? 0
        if length > 0, position >= length - max(30, length * 0.02) {
            setPlayed(episode, true)
            return
        }
        guard position > 1 else { return }
        progress[episode.id] = position
        played.remove(episode.id)
        saveListening()
    }

    func setPlayed(_ episode: PodcastItem, _ isPlayed: Bool) {
        if isPlayed {
            played.insert(episode.id)
            progress[episode.id] = nil
        } else {
            played.remove(episode.id)
        }
        saveListening()
    }

    /// The episode's Podcasting 2.0 chapters (empty without a chapters file).
    func chapters(for episode: PodcastItem) async throws -> [PodcastChapters.Chapter] {
        guard let url = episode.chaptersURL else { return [] }
        let target = try routed(url, exit: route(for: episode))
        return try JSONDecoder().decode(PodcastChapters.self, from: try await fetch(target)).visible
    }

    /// The episode's transcript as timed lines (empty without a readable one).
    func transcript(for episode: PodcastItem) async throws -> [TranscriptCue] {
        guard let transcript = episode.bestTranscript else { return [] }
        let target = try routed(transcript.url, exit: route(for: episode))
        return PodcastTranscript.parse(try await fetch(target), type: transcript.type)
    }

    // MARK: OPML

    /// Subscriptions as OPML 2.0, the format podcast apps exchange.
    func exportOPML() -> String {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let outlines = shows.map { "    <outline type=\"rss\" text=\"\(escape($0.title))\" title=\"\(escape($0.title))\" xmlUrl=\"\(escape($0.feedURL.absoluteString))\"/>" }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Transfuse Podcasts</title></head>
          <body>
        \(outlines.joined(separator: "\n"))
          </body>
        </opml>

        """
    }

    /// Follows every feed in an OPML file; returns how many were added (feeds that fail are skipped).
    @discardableResult
    func importOPML(_ data: Data) async -> (added: Int, failed: Int) {
        var added = 0, failed = 0
        for url in Self.feedURLs(inOPML: data) where !isFollowing(url) {
            do {
                try await follow(try await preview(url))
                added += 1
            } catch {
                failed += 1
            }
        }
        return (added, failed)
    }

    nonisolated static func feedURLs(inOPML data: Data) -> [URL] {
        final class Outlines: NSObject, XMLParserDelegate {
            var urls: [URL] = []
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                        attributes: [String: String] = [:]) {
                guard name.lowercased() == "outline" else { return }
                let value = attributes["xmlUrl"] ?? attributes["xmlurl"] ?? attributes["url"]
                if let value, let url = URL(string: value.trimmingCharacters(in: .whitespaces)), url.scheme?.hasPrefix("http") == true,
                   !urls.contains(url) {
                    urls.append(url)
                }
            }
        }
        let delegate = Outlines()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.urls
    }

    /// A feed URL from what someone typed or pasted (adds https://, accepts feed:// and podcast://).
    nonisolated static func feedURL(from address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        for scheme in ["feed://", "podcast://", "pcast://", "itpc://"] where text.lowercased().hasPrefix(scheme) {
            text = "https://" + text.dropFirst(scheme.count)
        }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard let url = URL(string: text), url.host?.contains(".") == true else { return nil }
        return url
    }

    // MARK: Storage

    private func store(_ episodes: [PodcastItem], for show: PodcastShow) {
        episodesByFeed[show.id] = episodes
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(episodes) { try? data.write(to: cacheURL(show), options: .atomic) }
    }

    private func loadCache(_ show: PodcastShow) -> [PodcastItem] {
        guard let data = try? Data(contentsOf: cacheURL(show)) else { return [] }
        return (try? JSONDecoder().decode([PodcastItem].self, from: data)) ?? []
    }

    /// One file per feed, named by a stable hash of its URL.
    private func cacheURL(_ show: PodcastShow) -> URL {
        var hash: UInt64 = 0xcbf29ce484222325 // FNV-1a
        for byte in show.feedURL.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return directory.appendingPathComponent(String(hash, radix: 16) + ".json")
    }

    private func saveShows() {
        if let data = try? JSONEncoder().encode(shows) { defaults.set(data, forKey: Key.shows) }
    }

    private func saveListening() {
        defaults.set(progress, forKey: Key.progress)
        defaults.set(Array(played), forKey: Key.played)
    }

    private nonisolated static func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Transfuse/0.1 (iOS podcast app)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw PodcastError.http(status) }
        return data
    }
}
