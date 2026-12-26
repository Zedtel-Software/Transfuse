import Foundation
import XCTest
@testable import TransfuseAPI

/// Music against a running Jellyfin (ios/scripts/jellyfin-fixture.sh): artists, lyrics, instant
/// mix and playlists.
final class JellyfinMusicTests: XCTestCase {
    private var api: JellyfinAPI!

    override func setUp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["JELLYFIN_TEST_SERVER"], let base = JellyfinAPI.normalise(server) else {
            throw XCTSkip("Set JELLYFIN_TEST_SERVER to run against Jellyfin")
        }
        api = JellyfinAPI(baseURL: base, token: nil, userID: nil, deviceID: "transfuse-music-\(UUID().uuidString.prefix(8))", deviceName: "Tests")
        let auth = try await api.authenticate(username: env["JELLYFIN_TEST_USER"] ?? "alex", password: env["JELLYFIN_TEST_PASSWORD"] ?? "")
        api.token = auth.accessToken
        api.userID = auth.user.id
    }

    private func song(_ name: String) async throws -> JellyfinItem {
        let page = try await api.items(JellyfinQuery(includeItemTypes: ["Audio"], searchTerm: name))
        return try XCTUnwrap(page.items.first { $0.name == name }, name)
    }

    func testArtistsAlbumsAndTopSongs() async throws {
        let artists = try await api.albumArtists()
        XCTAssertEqual(Set(artists.map(\.name)), ["Marah Vane", "The Lanterns"])
        let lanterns = try XCTUnwrap(artists.first { $0.name == "The Lanterns" })
        XCTAssertEqual(lanterns.type, "MusicArtist")

        let albums = try await api.items(JellyfinQuery(includeItemTypes: ["MusicAlbum"], sortBy: ["ProductionYear", "SortName"],
                                                       sortOrder: "Descending", albumArtistIDs: [lanterns.id]))
        XCTAssertEqual(albums.items.map(\.name), ["Northern Static"])
        let songs = try await api.items(JellyfinQuery(includeItemTypes: ["Audio"], sortBy: ["PlayCount", "SortName"], limit: 10,
                                                      artistIDs: [lanterns.id]))
        XCTAssertEqual(Set(songs.items.map(\.name)), ["Signal Fires", "Low Orbit"])
        XCTAssertEqual(songs.items.first?.artistItems?.first?.id, lanterns.id, "songs link back to their artist")
    }

    func testLyrics() async throws {
        let harbor = try await song("Harbor Lights")
        let found = try await api.lyrics(itemID: harbor.id)
        let lyrics = try XCTUnwrap(found, "the .lrc beside the MP3")
        XCTAssertTrue(lyrics.isSynced)
        XCTAssertEqual(lyrics.lyrics.map(\.text).first, "Lights along the harbor")
        XCTAssertEqual(lyrics.lyrics.compactMap(\.time), [1, 5.5, 10, 15])
        let amber = try await song("Amber Route")
        let none = try await api.lyrics(itemID: amber.id)
        XCTAssertNil(none, "no lyrics is nil, not an error")
    }

    func testInstantMix() async throws {
        let harbor = try await song("Harbor Lights")
        let mix = try await api.instantMix(from: harbor.id)
        XCTAssertFalse(mix.isEmpty)
        XCTAssertTrue(mix.allSatisfy { $0.type == "Audio" })
    }

    func testPlaylistLifecycle() async throws {
        let harbor = try await song("Harbor Lights")
        let orbit = try await song("Low Orbit")
        let id = try await api.createPlaylist(name: "Transfuse Test \(UUID().uuidString.prefix(4))", itemIDs: [harbor.id])
        do {
            try await api.addToPlaylist(id, itemIDs: [orbit.id, harbor.id])
            var entries = try await api.playlistItems(id)
            XCTAssertEqual(entries.map(\.name), ["Harbor Lights", "Low Orbit", "Harbor Lights"], "the API itself allows duplicates")
            // Jellyfin 12.1 gives both copies of a song the same entry id, so they can only be removed
            // together; the app's `add` skips songs already in the playlist for that reason.
            XCTAssertEqual(entries[0].playlistItemId, entries[2].playlistItemId)
            XCTAssertNotEqual(entries[0].playlistItemId, entries[1].playlistItemId)

            let page = try await api.items(JellyfinQuery(includeItemTypes: ["Playlist"]))
            let listed = try XCTUnwrap(page.items.first { $0.id == id })
            XCTAssertEqual(listed.mediaType, "Audio")

            try await api.removeFromPlaylist(id, entryIDs: [try XCTUnwrap(entries.last?.playlistItemId)])
            entries = try await api.playlistItems(id)
            XCTAssertEqual(entries.map(\.name), ["Low Orbit"])
        } catch {
            try? await api.deleteItem(id)
            throw error
        }
        try await api.deleteItem(id)
        let after = try await api.items(JellyfinQuery(includeItemTypes: ["Playlist"]))
        XCTAssertFalse(after.items.contains { $0.id == id })
    }
}

/// The Audio tab's shelves through the app's connection.
@MainActor
final class JellyfinMusicConnectionTests: XCTestCase {
    func testMusicShelvesAndFavourites() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["JELLYFIN_TEST_SERVER"] else { throw XCTSkip("Set JELLYFIN_TEST_SERVER") }
        let suite = "JellyfinMusicConnectionTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let connection = JellyfinConnection(defaults: defaults)
        try await connection.connect(to: server, username: env["JELLYFIN_TEST_USER"] ?? "alex", password: env["JELLYFIN_TEST_PASSWORD"] ?? "")
        await connection.refreshMusic()
        XCTAssertEqual(Set(connection.artists.map(\.name)), ["Marah Vane", "The Lanterns"])

        let marah = try XCTUnwrap(connection.artists.first { $0.name == "Marah Vane" })
        let albums = try await connection.albums(by: marah)
        XCTAssertEqual(albums.map(\.name), ["Slow Tides"])
        let top = try await connection.topSongs(by: marah)
        XCTAssertEqual(top.count, 3)

        // A liked song goes to Liked Songs, not the film My List.
        let song = try XCTUnwrap(top.first)
        let wasFavourite = connection.isFavorite(song)
        try await connection.toggleFavorite(song)
        XCTAssertNotEqual(connection.isFavorite(song), wasFavourite)
        XCTAssertFalse(connection.favorites.contains { $0.id == song.id })
        await connection.refreshMusic()
        XCTAssertEqual(connection.favoriteTracks.contains { $0.id == song.id }, !wasFavourite)
        try await connection.toggleFavorite(song)

        // Playlists through the connection keep its list current.
        let created = try await connection.createPlaylist(named: "Transfuse Shelf Test", with: [song])
        let id = try XCTUnwrap(created)
        let playlist = try XCTUnwrap(connection.playlists.first { $0.id == id })
        try await connection.add([song], to: playlist)
        let entries = try await connection.playlistItems(playlist)
        XCTAssertEqual(entries.map(\.id), [song.id], "adding a song that's already there is skipped")
        try await connection.remove(entries, from: playlist)
        let emptied = try await connection.playlistItems(playlist)
        XCTAssertTrue(emptied.isEmpty)
        try await connection.delete(playlist: playlist)
        XCTAssertFalse(connection.playlists.contains { $0.id == id })

        await connection.disconnect()
        XCTAssertTrue(connection.artists.isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }
}
