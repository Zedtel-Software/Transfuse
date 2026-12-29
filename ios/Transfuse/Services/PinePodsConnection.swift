import Foundation
import Observation

/// The podcast library from a PinePods server: its shows, episodes, text and audio, with
/// positions kept in step both ways.
@MainActor
@Observable
final class PinePodsConnection {
    private static let account = "pinepods"

    private(set) var address = UserDefaults.standard.string(forKey: "pinepodsURL") ?? ""
    private(set) var syncing = false
    private(set) var status = ""
    /// Server episodes by audio URL.
    @ObservationIgnored private var episodes: [String: PinePodsAPI.Episode] = [:]
    @ObservationIgnored private var user: Int?
    @ObservationIgnored private var lastSent = Date.distantPast
    @ObservationIgnored private var lastEpisode = ""

    var isConfigured: Bool { api != nil }

    private var api: PinePodsAPI? {
        guard let url = URL(string: address), url.scheme != nil, let key = Keychain.read(account: Self.account) else { return nil }
        return PinePodsAPI(base: url, key: key)
    }

    func connect(address: String, key: String, library: PodcastLibrary) async {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        self.address = text
        UserDefaults.standard.set(text, forKey: "pinepodsURL")
        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines), account: Self.account)
        user = nil
        await sync(library)
    }

    var shared: SharedSources.PinePods? {
        guard !address.isEmpty, let key = Keychain.read(account: Self.account) else { return nil }
        return .init(url: address, key: key)
    }

    func disconnect(_ library: PodcastLibrary) {
        library.releaseManaged()
        Keychain.delete(account: Self.account)
        UserDefaults.standard.removeObject(forKey: "pinepodsURL")
        UserDefaults.standard.removeObject(forKey: "pinepodsAgreed")
        address = ""
        status = ""
        episodes = [:]
        user = nil
    }

    func sync(_ library: PodcastLibrary) async {
        guard let api, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let id = try await api.userID()
            user = id
            let shows = try await api.shows(user: id)
            var synced = 0, failed = 0
            for show in shows {
                guard let feed = URL(string: show.feedurl) else { continue }
                guard let listed = try? await api.episodes(user: id, show: show.podcastid) else { failed += 1; continue }
                for episode in listed { episodes[episode.episodeurl] = episode }
                let items = listed.compactMap { e -> PodcastItem? in
                    guard let audio = URL(string: e.episodeurl) else { return nil }
                    return PodcastItem(id: e.episodeurl, feedURL: feed, title: PodcastText.plain(e.episodetitle ?? "Episode"),
                                       summary: PodcastText.plain(e.episodedescription ?? ""), published: e.episodepubdate.flatMap(PinePodsAPI.date),
                                       duration: e.episodeduration.flatMap { $0 > 0 ? $0 : nil }, audioURL: audio,
                                       artwork: e.episodeartwork.flatMap { URL(string: $0) })
                }
                library.adopt(PodcastShow(feedURL: feed, title: show.podcastname ?? feed.host() ?? "Podcast",
                                          author: show.author ?? "", summary: PodcastText.plain(show.description ?? ""),
                                          artwork: show.artworkurl.flatMap { URL(string: $0) }), episodes: items)
                synced += 1
                for local in library.episodesByFeed[feed.absoluteString] ?? [] {
                    guard let remote = episodes[local.audioURL.absoluteString] else { continue }
                    await reconcile(local, with: remote, library: library, api: api, user: id)
                }
            }
            status = "\(synced) shows from PinePods" + (failed > 0 ? ", \(failed) didn't load" : "")
        } catch {
            status = error.localizedDescription
        }
    }

    func quotes(_ term: String) async throws -> [PinePodsAPI.QuoteHit] {
        guard let api else { return [] }
        return try await api.quotes(term)
    }

    /// Brings one episode's position into step, in whichever direction is newer.
    private func reconcile(_ item: PodcastItem, with remote: PinePodsAPI.Episode, library: PodcastLibrary,
                           api: PinePodsAPI, user: Int) async {
        let key = item.audioURL.absoluteString
        let base = agreed[key]
        if library.isPlayed(item) {
            if remote.completed != true { try? await api.complete(remote, user: user) }
            return
        }
        let local = library.resumePosition(item)
        if remote.completed == true {
            // Finished elsewhere, unless this iPad has moved since (listening again).
            if base == nil || abs(local - (base ?? 0)) < 2 { library.setPlayed(item, true) }
            return
        }
        let server = remote.listenduration ?? 0
        let position = PinePodsAPI.merge(local: local, remote: server, base: base)
        guard position > 1 else { return }
        if abs(position - local) >= 2 { library.saveProgress(item, position: position, duration: item.duration) }
        if abs(position - server) >= 2 {
            // If the server doesn't take it, leave the old agreement so the next sync tries again.
            do { try await api.record(position: position, episode: remote, user: user) } catch { return }
        }
        remember(key, position)
    }

    private var agreed: [String: Double] {
        (UserDefaults.standard.dictionary(forKey: "pinepodsAgreed") as? [String: Double]) ?? [:]
    }

    private func remember(_ key: String, _ position: TimeInterval) {
        var all = agreed
        all[key] = position
        UserDefaults.standard.set(all, forKey: "pinepodsAgreed")
    }

    /// The server's copy, when it has one: ad times only fit that copy.
    func stream(for item: PodcastItem) -> URL? {
        guard let api, let user, let episode = episodes[item.audioURL.absoluteString], episode.downloaded == true else { return nil }
        return api.streamURL(episode: episode, user: user)
    }

    func segments(for item: PodcastItem) async -> [PinePodsAPI.Segment] {
        guard stream(for: item) != nil, let api, let user, let episode = episodes[item.audioURL.absoluteString] else { return [] }
        return (try? await api.segments(episode: episode, user: user)) ?? []
    }

    func transcript(for item: PodcastItem) async -> [TranscriptCue] {
        guard let api, let user, let episode = episodes[item.audioURL.absoluteString] else { return [] }
        return (try? await api.transcript(episode: episode, user: user)) ?? []
    }

    /// Called as an episode plays; sends at most every 15 seconds.
    func record(_ item: PodcastItem, position: TimeInterval, duration: TimeInterval?) {
        guard let api, let user, let episode = episodes[item.audioURL.absoluteString] else { return }
        let changed = lastEpisode != item.id
        guard changed || Date().timeIntervalSince(lastSent) >= 15 else { return }
        lastEpisode = item.id
        lastSent = Date()
        let length = duration ?? episode.episodeduration ?? 0
        Task {
            if (try? await api.record(position: position, episode: episode, user: user)) != nil {
                remember(item.audioURL.absoluteString, position)
            }
            if length > 0, position >= length - max(30, length * 0.02) { try? await api.complete(episode, user: user) }
        }
    }
}
