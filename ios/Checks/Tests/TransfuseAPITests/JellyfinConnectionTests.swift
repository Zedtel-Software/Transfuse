import Foundation
import XCTest
@testable import TransfuseAPI

/// The app's Jellyfin connection against a running Jellyfin (see JellyfinIntegrationTests).
@MainActor
final class JellyfinConnectionTests: XCTestCase {
    func testConnectRefreshPlayAndSignOut() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["JELLYFIN_TEST_SERVER"] else { throw XCTSkip("Set JELLYFIN_TEST_SERVER") }
        let suite = "JellyfinConnectionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)

        let connection = JellyfinConnection(defaults: defaults)
        XCTAssertEqual(connection.state, .notConfigured)
        do {
            try await connection.connect(to: server, username: "alex", password: "wrong")
            XCTFail("wrong password")
        } catch let error as ServerError {
            XCTAssertEqual(error.status, 401)
            XCTAssertEqual(connection.state, .notConfigured)
        }

        try await connection.connect(to: server, username: env["JELLYFIN_TEST_USER"] ?? "alex", password: env["JELLYFIN_TEST_PASSWORD"] ?? "")
        XCTAssertEqual(connection.state, .connected)
        XCTAssertEqual(connection.userName, "alex")
        XCTAssertEqual(Set(connection.libraries.compactMap(\.collectionType)), ["movies", "tvshows", "music"])
        XCTAssertEqual(connection.movies.map(\.name), ["Neon Harvest (2025)", "Polyglot (2024)"])
        XCTAssertEqual(connection.shows.map(\.name), ["The Coastal Line"])
        XCTAssertEqual(Set(connection.albums.map(\.name)), ["Slow Tides", "Northern Static"])
        XCTAssertEqual(connection.movieCount, 2)

        // Cards for the design's rails.
        let movieItem = try XCTUnwrap(connection.movies.first { $0.name.hasPrefix("Neon Harvest") })
        let card = connection.movie(movieItem)
        XCTAssertEqual(card.year, 2025)
        XCTAssertEqual(card.runtime, "40s")
        XCTAssertNotNil(card.artwork)

        // Episodes and tracks in order.
        let episodes = try await connection.episodes(of: try XCTUnwrap(connection.shows.first))
        XCTAssertEqual(episodes.compactMap(\.episodeLabel), ["S2 E5", "S2 E6"])
        let albumItem = try XCTUnwrap(connection.albums.first { $0.name == "Slow Tides" })
        let tracks = try await connection.tracks(of: albumItem)
        XCTAssertEqual(tracks.count, 3)
        let albumCard = connection.album(albumItem)
        XCTAssertEqual(albumCard.artist, "Marah Vane")
        XCTAssertEqual(albumCard.jellyfinID, albumItem.id)
        let track = connection.track(tracks[0])
        XCTAssertEqual([track.title, track.artist, track.album], ["Harbor Lights", "Marah Vane", "Slow Tides"])
        XCTAssertEqual(track.duration, 20, accuracy: 1)
        XCTAssertEqual(JellyfinConnection.hue("Slow Tides"), JellyfinConnection.hue("Slow Tides"))

        // Play from 10 s, stop at 21 s: Continue Watching picks it up with the new position.
        var video = try await connection.playable(movieItem)
        let stream = try XCTUnwrap(video.jellyfin)
        XCTAssertEqual(video.url, stream.url)
        XCTAssertTrue(video.chapters.isEmpty, "Neon Harvest has no chapters")

        let polyglot = try XCTUnwrap(connection.movies.first { $0.name.hasPrefix("Polyglot") })
        let chaptered = try await connection.playable(polyglot)
        XCTAssertEqual(chaptered.chapters.map(\.title), ["Opening", "Second Act", "Finale"])
        XCTAssertEqual(chaptered.chapters.map(\.time), ["0:00", "0:06", "0:14"])
        XCTAssertEqual(chaptered.chapterMarks.count, 2, "no mark at 0")
        XCTAssertEqual(chaptered.chapterMarks.first ?? 0, 0.3, accuracy: 0.02)
        if let stopped = chaptered.jellyfin { await connection.reportStopped(stopped, position: 0) }
        await connection.reportStart(stream, position: 10)
        await connection.reportProgress(stream, position: 21, paused: true)
        await connection.reportStopped(stream, position: 21)
        let resumed = try XCTUnwrap(connection.continueWatching.first { $0.id == movieItem.id })
        XCTAssertEqual(resumed.resumePosition, 21, accuracy: 0.5)
        video = try await connection.playable(resumed)
        XCTAssertEqual(video.position, 21, accuracy: 0.5, "playing again resumes")
        let fromStart = try await connection.playable(resumed, fromStart: true)
        XCTAssertEqual(fromStart.position, 0)
        let continueCard = connection.continueItem(resumed)
        XCTAssertEqual(continueCard.subtitle, "19s left")

        // Episodes come with Up Next.
        let firstEpisode = try XCTUnwrap(episodes.first)
        let episodeVideo = try await connection.playable(firstEpisode)
        XCTAssertEqual(episodeVideo.upNext, "S2 E6 · The Coastal Line - S02E06")
        let nextVideo = try await connection.playableNext(try XCTUnwrap(episodeVideo.upNextID))
        XCTAssertEqual(nextVideo.title, "The Coastal Line - S02E06")
        XCTAssertNil(nextVideo.upNextID)

        // My List.
        XCTAssertFalse(connection.isFavorite(movieItem))
        try await connection.toggleFavorite(movieItem)
        XCTAssertTrue(connection.isFavorite(movieItem))
        XCTAssertEqual(connection.favorites.map(\.id), [movieItem.id])
        try await connection.toggleFavorite(movieItem)
        XCTAssertFalse(connection.isFavorite(movieItem))

        // A new launch finds the server, user and token.
        let relaunched = JellyfinConnection(defaults: defaults)
        XCTAssertEqual(relaunched.state, .connecting)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.state, .connected)
        XCTAssertEqual(relaunched.movies.count, 2)

        let search = try await relaunched.search("coastal")
        XCTAssertTrue(search.contains { $0.name == "The Coastal Line" })

        await connection.disconnect()
        XCTAssertEqual(connection.state, .notConfigured)
        XCTAssertNil(defaults.string(forKey: "JellyfinURL"))
        // The token was logged out on the server: the relaunched copy is signed out on refresh.
        await relaunched.refresh()
        XCTAssertEqual(relaunched.state, .signedOut)
    }
}

@MainActor
final class JellyfinQuickConnectTests: XCTestCase {
    func testQuickConnectSignIn() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["JELLYFIN_TEST_SERVER"], let base = JellyfinAPI.normalise(server) else { throw XCTSkip("Set JELLYFIN_TEST_SERVER") }
        let suite = "JellyfinQuickConnectTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let connection = JellyfinConnection(defaults: defaults)
        let code = try await connection.beginQuickConnect(at: server)

        // Another device that is signed in approves the code.
        var approver = JellyfinAPI(baseURL: base, token: nil, userID: nil, deviceID: "approver-\(UUID().uuidString.prefix(6))", deviceName: "Approver")
        let auth = try await approver.authenticate(username: env["JELLYFIN_TEST_USER"] ?? "alex", password: env["JELLYFIN_TEST_PASSWORD"] ?? "")
        approver.token = auth.accessToken
        approver.userID = auth.user.id
        let approve = Task.detached { try await approver.authorizeQuickConnect(code: code) }

        try await connection.finishQuickConnect(interval: .milliseconds(300), timeout: .seconds(20))
        try await approve.value
        XCTAssertEqual(connection.state, .connected)
        XCTAssertEqual(connection.userName, "alex")
        XCTAssertFalse(connection.movies.isEmpty)
        await connection.disconnect()
    }
}

/// Streaming limits: saved per install and applied to every PlaybackInfo.
final class JellyfinQualityTests: XCTestCase {
    @MainActor
    func testQualityPersistsAndFollowsTheNetwork() async throws {
        let suite = "transfuse-quality-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set("http://127.0.0.1:8096", forKey: "JellyfinURL")
        let connection = JellyfinConnection(defaults: defaults)
        XCTAssertEqual(connection.wifiQuality, .original)
        XCTAssertEqual(connection.cellularQuality, .mbps4)
        XCTAssertFalse(connection.readsMKVs, "a trial, so off until you turn it on")
        connection.readsMKVs = true
        XCTAssertTrue(JellyfinConnection(defaults: defaults).readsMKVs)
        XCTAssertEqual(connection.api?.maxStreamingBitrate, 120_000_000)
        connection.cellularQuality = .mbps1_5
        connection.onExpensiveNetwork = true
        XCTAssertEqual(connection.api?.maxStreamingBitrate, 1_500_000)
        connection.onExpensiveNetwork = false
        connection.wifiQuality = .mbps8
        XCTAssertEqual(connection.api?.maxStreamingBitrate, 8_000_000)

        let relaunched = JellyfinConnection(defaults: defaults)
        XCTAssertEqual(relaunched.wifiQuality, .mbps8)
        XCTAssertEqual(relaunched.cellularQuality, .mbps1_5)
        defaults.removePersistentDomain(forName: suite)
    }
}
