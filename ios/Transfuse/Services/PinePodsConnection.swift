import Foundation
import Observation

/// Keeps the podcast library in step with a PinePods server: follows what you follow there,
/// brings positions over, and sends back where you got to.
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

    func disconnect() {
        Keychain.delete(account: Self.account)
        UserDefaults.standard.removeObject(forKey: "pinepodsURL")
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
            var followed = 0, failed = 0
            for show in shows {
                guard let feed = URL(string: show.feedurl) else { continue }
                if !library.isFollowing(feed) {
                    do { try await library.follow(address: show.feedurl) } catch { failed += 1; continue }
                }
                followed += 1
                let listed = (try? await api.episodes(user: id, show: show.podcastid)) ?? []
                for episode in listed { episodes[episode.episodeurl] = episode }
                for local in library.episodesByFeed[feed.absoluteString] ?? [] {
                    guard let remote = episodes[local.audioURL.absoluteString] else { continue }
                    if remote.completed == true {
                        library.setPlayed(local, true)
                    } else if let at = remote.listenduration, at > 1 {
                        library.saveProgress(local, position: at, duration: local.duration)
                    }
                }
            }
            status = "\(followed) shows synced" + (failed > 0 ? ", \(failed) feeds didn't load" : "")
        } catch {
            status = error.localizedDescription
        }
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
            try? await api.record(position: position, episode: episode, user: user)
            if length > 0, position >= length - max(30, length * 0.02) { try? await api.complete(episode, user: user) }
        }
    }
}
