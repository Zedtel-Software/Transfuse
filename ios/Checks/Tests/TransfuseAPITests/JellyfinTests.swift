import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TransfuseAPI

/// Decoding and helpers. These always run.
final class JellyfinUnitTests: XCTestCase {
    func testDecodesItemsAsJellyfinWritesThem() throws {
        // Trimmed from Jellyfin 12.1 (/Items?includeItemTypes=Movie).
        let json = Data("""
        {"Items":[{"Name":"Neon Harvest (2025)","ServerId":"50ea","Id":"11d654c7","DateCreated":"2026-10-10T22:06:53.6363665Z",
        "Container":"mov,mp4","RunTimeTicks":400000000,"ProductionYear":2025,"IsFolder":false,"Type":"Movie",
        "UserData":{"PlaybackPositionTicks":150000000,"PlayedPercentage":37.5,"PlayCount":0,"IsFavorite":false,"Played":false},
        "ImageTags":{"Primary":"9b30717518c6"},"BackdropImageTags":[],"ImageBlurHashes":{"Primary":{"9b30717518c6":"W~L4"}},
        "MediaType":"Video"}],"TotalRecordCount":1,"StartIndex":0}
        """.utf8)
        let page = try JSONDecoder.jellyfin.decode(JellyfinItems.self, from: json)
        let movie = try XCTUnwrap(page.items.first)
        XCTAssertEqual(movie.name, "Neon Harvest (2025)")
        XCTAssertEqual(movie.runtime, 40)
        XCTAssertEqual(movie.resumePosition, 15)
        XCTAssertEqual(movie.progress, 0.375, accuracy: 0.0001)
        XCTAssertEqual(movie.imageTags?.primary, "9b30717518c6")
        XCTAssertEqual(page.totalRecordCount, 1)
        XCTAssertNotNil(movie.dateCreated)
    }

    func testEpisodeLabel() throws {
        let json = Data(#"{"Id":"e","Name":"Static Bloom","Type":"Episode","ParentIndexNumber":2,"IndexNumber":5,"SeriesName":"The Coastal Line"}"#.utf8)
        let episode = try JSONDecoder.jellyfin.decode(JellyfinItem.self, from: json)
        XCTAssertEqual(episode.episodeLabel, "S2 E5")
    }

    func testNormalisesAddresses() {
        XCTAssertEqual(JellyfinAPI.normalise("media.local")?.absoluteString, "http://media.local:8096")
        XCTAssertEqual(JellyfinAPI.normalise("192.168.1.20/")?.absoluteString, "http://192.168.1.20:8096")
        XCTAssertEqual(JellyfinAPI.normalise("https://jelly.example.com/")?.absoluteString, "https://jelly.example.com")
        XCTAssertEqual(JellyfinAPI.normalise("http://192.168.1.5:8096/web/#/home.html")?.absoluteString, "http://192.168.1.5:8096")
        XCTAssertEqual(JellyfinAPI.normalise("https://example.com/jellyfin")?.absoluteString, "https://example.com/jellyfin")
        XCTAssertNil(JellyfinAPI.normalise("ftp://x"))
    }

    func testAuthorizationHeader() {
        var api = JellyfinAPI(baseURL: URL(string: "http://h:8096")!, token: nil, userID: nil, deviceID: "dev-1", deviceName: "Alex's \"iPhone\"")
        XCTAssertEqual(api.authorization, #"MediaBrowser Client="Transfuse", Device="Alex%27s %22iPhone%22", DeviceId="dev-1", Version="0.1.0""#)
        api.token = "abc"
        XCTAssertTrue(api.authorization.hasSuffix(#", Token="abc""#))
    }

    func testSegmentsMapToSmartSkip() throws {
        let json = Data(#"{"Items":[{"Id":"a","ItemId":"i","Type":"Intro","StartTicks":50000000,"EndTicks":350000000},{"Id":"b","ItemId":"i","Type":"Outro","StartTicks":15000000000,"EndTicks":18000000000},{"Id":"c","ItemId":"i","Type":"Unknown","StartTicks":0,"EndTicks":10}],"TotalRecordCount":3}"#.utf8)
        let page = try JSONDecoder.jellyfin.decode(JellyfinSegmentPage.self, from: json)
        XCTAssertEqual(page.items.count, 3)
        XCTAssertEqual(page.items[0].start, 5)
        let skips = MainActor.assumeIsolated { page.items.compactMap { JellyfinConnection.skip($0, runtime: 1800) } }
        XCTAssertEqual(skips.map(\.kind), [.intro, .outro])
        XCTAssertEqual(skips[0].start, 5.0 / 1800, accuracy: 1e-9)
        XCTAssertEqual(skips[1].end, 1, accuracy: 1e-9)
    }

    func testDecodesTrickplayManifest() throws {
        let json = #"{"Id":"a","Name":"E","Type":"Episode","Trickplay":{"FB52db":{"320":{"Width":320,"Height":180,"TileWidth":10,"TileHeight":10,"ThumbnailCount":66,"Interval":10000,"Bandwidth":1}}}}"#
        let item = try JSONDecoder.jellyfin.decode(JellyfinItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.trickplay?["FB52db"]?["320"]?.thumbnailCount, 66)
    }

    func testTrickplayTiles() throws {
        let sheets = [URL(string: "http://jf/0.jpg")!, URL(string: "http://jf/1.jpg")!]
        let trickplay = Trickplay(width: 320, height: 180, columns: 10, rows: 10, count: 150, interval: 10, sheets: sheets)
        XCTAssertEqual(trickplay.tile(at: 0), .init(sheet: sheets[0], column: 0, row: 0))
        XCTAssertEqual(trickplay.tile(at: 9.9), .init(sheet: sheets[0], column: 0, row: 0))
        XCTAssertEqual(trickplay.tile(at: 125), .init(sheet: sheets[0], column: 2, row: 1))
        XCTAssertEqual(trickplay.tile(at: 1000), .init(sheet: sheets[1], column: 0, row: 0))
        XCTAssertEqual(trickplay.tile(at: 99_999), .init(sheet: sheets[1], column: 9, row: 4), "clamped to the last still")
        XCTAssertEqual(trickplay.tile(at: -5), .init(sheet: sheets[0], column: 0, row: 0))

        let json = Data(#"{"Id":"m1","Name":"M","Type":"Movie","Trickplay":{"src1":{"320":{"Width":320,"Height":180,"TileWidth":10,"TileHeight":10,"ThumbnailCount":150,"Interval":10000,"Bandwidth":414}}}}"#.utf8)
        let item = try JSONDecoder.jellyfin.decode(JellyfinItem.self, from: json)
        let api = JellyfinAPI(baseURL: URL(string: "http://jf:8096")!, token: "tok", userID: "u", deviceID: "d", deviceName: "n")
        let decoded = try XCTUnwrap(api.trickplay(item, mediaSourceID: "src1"))
        XCTAssertEqual(decoded.interval, 10)
        XCTAssertEqual(decoded.sheets.map(\.path), ["/Videos/m1/Trickplay/320/0.jpg", "/Videos/m1/Trickplay/320/1.jpg"])
        XCTAssertTrue(decoded.sheets[0].absoluteString.contains("ApiKey=tok"))
        XCTAssertNil(api.trickplay(item, mediaSourceID: "other"))
    }

    func testImageURLs() throws {
        let api = JellyfinAPI(baseURL: URL(string: "http://h:8096")!, token: "t", userID: "u", deviceID: "d", deviceName: "n")
        let json = Data(#"{"Id":"ep","Name":"x","Type":"Episode","SeriesId":"s1","SeriesPrimaryImageTag":"st","ParentBackdropItemId":"s1","ParentBackdropImageTags":["bt"]}"#.utf8)
        let episode = try JSONDecoder.jellyfin.decode(JellyfinItem.self, from: json)
        XCTAssertEqual(api.posterURL(episode)?.absoluteString, "http://h:8096/Items/s1/Images/Primary?tag=st&maxWidth=500&quality=90")
        XCTAssertEqual(api.backdropURL(episode)?.absoluteString, "http://h:8096/Items/s1/Images/Backdrop?tag=bt&maxWidth=1600&quality=90")
    }
}

/// Against a running Jellyfin (ios/scripts/jellyfin-fixture.sh), e.g.
/// JELLYFIN_TEST_SERVER=http://127.0.0.1:8096 JELLYFIN_TEST_USER=alex JELLYFIN_TEST_PASSWORD=jelly-secret
final class JellyfinIntegrationTests: XCTestCase {
    private var api: JellyfinAPI!

    override func setUp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["JELLYFIN_TEST_SERVER"], let base = JellyfinAPI.normalise(server) else {
            throw XCTSkip("Set JELLYFIN_TEST_SERVER to run against Jellyfin")
        }
        api = JellyfinAPI(baseURL: base, token: nil, userID: nil, deviceID: "transfuse-tests-\(UUID().uuidString.prefix(8))", deviceName: "Tests")
        let auth = try await api.authenticate(username: env["JELLYFIN_TEST_USER"] ?? "alex", password: env["JELLYFIN_TEST_PASSWORD"] ?? "")
        api.token = auth.accessToken
        api.userID = auth.user.id
    }

    func testPublicInfoAndWrongPassword() async throws {
        let info = try await api.publicInfo()
        XCTAssertFalse(info.version.isEmpty)
        var anonymous = api!
        anonymous.token = nil
        do {
            _ = try await anonymous.authenticate(username: "alex", password: "nope")
            XCTFail("wrong password")
        } catch let error as ServerError {
            XCTAssertEqual(error.status, 401)
        }
    }

    func testLibrariesAndItems() async throws {
        let views = try await api.views()
        XCTAssertEqual(Set(views.compactMap(\.collectionType)), ["movies", "tvshows", "music"])
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        XCTAssertEqual(movies.items.map(\.name), ["Neon Harvest (2025)", "Polyglot (2024)"])
        XCTAssertEqual(movies.items.first?.runtime ?? 0, 40, accuracy: 1)
        let episodes = try await api.items(JellyfinQuery(includeItemTypes: ["Episode"], sortBy: ["ParentIndexNumber", "IndexNumber"]))
        XCTAssertEqual(episodes.items.compactMap(\.episodeLabel), ["S2 E5", "S2 E6"])
        XCTAssertEqual(episodes.items.first?.seriesName, "The Coastal Line")
        let albums = try await api.items(JellyfinQuery(includeItemTypes: ["MusicAlbum"]))
        XCTAssertEqual(Set(albums.items.map(\.name)), ["Slow Tides", "Northern Static"])
        let album = try XCTUnwrap(albums.items.first { $0.name == "Slow Tides" })
        XCTAssertEqual(album.albumArtist, "Marah Vane")
        let tracks = try await api.items(JellyfinQuery(parentID: album.id, includeItemTypes: ["Audio"], sortBy: ["IndexNumber"]))
        XCTAssertEqual(tracks.items.map(\.name), ["Harbor Lights", "Amber Route", "Paper Cities"])
        // "Latest" can lag a moment behind a fresh scan or restart.
        let moviesView = views.first { $0.collectionType == "movies" }?.id
        var latest = try await api.latest(parentID: moviesView)
        if latest.isEmpty {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            latest = try await api.latest(parentID: moviesView)
        }
        XCTAssertFalse(latest.isEmpty)
    }

    func testPlayReportAndResume() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Neon Harvest") })
        let stream = try await api.stream(for: movie)
        XCTAssertEqual(stream.method, .directPlay, "iOS plays H.264/AAC MP4 directly")
        XCTAssertEqual(stream.audioTracks.count, 1)
        XCTAssertEqual(stream.audioIndex, stream.audioTracks.first?.index)
        XCTAssertNil(stream.subtitleIndex)
        XCTAssertTrue(stream.url.absoluteString.contains("/Videos/\(movie.id)/stream?static=true"))

        var request = URLRequest(url: stream.url)
        request.setValue("bytes=0-99", forHTTPHeaderField: "Range")
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206, "AVPlayer needs Range support")
        XCTAssertEqual(data.count, 100)

        try await api.reportStart(stream, position: 0)
        try await api.reportProgress(stream, position: 12, paused: false)
        try await api.reportStopped(stream, position: 12)
        let resume = try await api.resume()
        let entry = try XCTUnwrap(resume.first { $0.id == movie.id }, "Continue Watching lists the movie")
        XCTAssertEqual(entry.resumePosition, 12, accuracy: 0.5)

        try await api.setPlayed(movie.id, true)
        let played = try await api.item(movie.id)
        XCTAssertTrue(played.isPlayed)
        try await api.setPlayed(movie.id, false)
    }

    func testSwitchingTracks() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Polyglot") })
        let stream = try await api.stream(for: movie)
        XCTAssertEqual(stream.method, .transcode, "iOS can't play MKV: the server converts it to HLS")
        XCTAssertEqual(stream.audioTracks.map(\.language), ["eng", "deu"])
        XCTAssertEqual(stream.audioTrack?.language, "eng")
        XCTAssertEqual(Set(stream.subtitleTracks.compactMap(\.language)), ["eng", "fra"])
        let french = try XCTUnwrap(stream.subtitleTracks.first { $0.language == "fra" })
        XCTAssertEqual(french.isExternal, true)
        let english = try XCTUnwrap(stream.subtitleTracks.first { $0.language == "eng" })
        XCTAssertTrue(stream.switchesLocally(subtitle: english), "text subtitles come as HLS renditions")

        // Text subtitles are all in the master playlist, named as Jellyfin names them.
        let (master, _) = try await URLSession.shared.data(from: stream.url)
        let playlist = String(decoding: master, as: UTF8.self)
        XCTAssertTrue(playlist.contains("TYPE=SUBTITLES"))
        XCTAssertTrue(playlist.contains("NAME=\"\(english.displayTitle ?? "")\""))

        // Another audio track takes a new stream with only that track.
        let german = try XCTUnwrap(stream.audioTracks.first { $0.language == "deu" })
        let switched = try await api.stream(stream, audioIndex: german.index, subtitleIndex: english.index)
        XCTAssertEqual(switched.method, .transcode)
        XCTAssertNotEqual(switched.playSessionID, stream.playSessionID)
        XCTAssertEqual(switched.audioIndex, german.index)
        XCTAssertEqual(switched.subtitleIndex, english.index)
        XCTAssertTrue(switched.url.absoluteString.contains("AudioStreamIndex=\(german.index)"))

        let off = try await api.stream(switched, audioIndex: german.index, subtitleIndex: nil)
        XCTAssertNil(off.subtitleIndex)
        XCTAssertEqual(off.audioIndex, german.index)
    }

    func testChapters() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Polyglot") })
        let chapters = try await api.chapters(itemID: movie.id)
        XCTAssertEqual(chapters.map(\.name), ["Opening", "Second Act", "Finale"])
        XCTAssertEqual(chapters.map(\.start), [0, 6, 14])
        // Stills exist once Jellyfin has extracted them (it can still be working on a fresh scan).
        if let tag = chapters[1].imageTag {
            let url = try XCTUnwrap(api.chapterImageURL(itemID: movie.id, index: 1, tag: tag))
            let (data, response) = try await URLSession.shared.data(from: url)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertEqual(data.prefix(2), Data([0xFF, 0xD8]), "a JPEG")
        }
        // Trickplay, once Jellyfin has generated it.
        let details = try await api.playbackDetails(itemID: movie.id)
        if let trickplay = api.trickplay(details, mediaSourceID: movie.id), let tile = trickplay.tile(at: 0) {
            XCTAssertGreaterThan(trickplay.count, 0)
            let (data, response) = try await URLSession.shared.data(from: tile.sheet)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertEqual(data.prefix(2), Data([0xFF, 0xD8]), "a JPEG tile sheet")
        }
        let neon = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Neon Harvest") })
        let none = try await api.chapters(itemID: neon.id)
        XCTAssertTrue(none.allSatisfy { $0.name != "Opening" })
    }

    func testDetailsAndSimilar() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Neon Harvest") })
        let details = try await api.details(itemID: movie.id)
        XCTAssertEqual(details.id, movie.id)
        XCTAssertEqual(details.productionYear, 2025)
        XCTAssertNotNil(details.people, "fields=People returns the (empty) list")
        let similar = try await api.similar(itemID: movie.id)
        XCTAssertFalse(similar.contains { $0.id == movie.id })

        let json = Data(#"{"Id":"m","Name":"M","Type":"Movie","People":[{"Name":"Ada Vance","Id":"p1","Role":"Mara","Type":"Actor","PrimaryImageTag":"t1"},{"Name":"Ivo Lund","Id":"p2","Type":"Director"}],"Taglines":["Light travels."],"Studios":[{"Name":"Zedtel Pictures","Id":"s1"}],"RemoteTrailers":[{"Url":"https://example.com/t","Name":"Trailer"}]}"#.utf8)
        let decoded = try JSONDecoder.jellyfin.decode(JellyfinItem.self, from: json)
        XCTAssertEqual(decoded.people?.map(\.name), ["Ada Vance", "Ivo Lund"])
        XCTAssertEqual(decoded.people?.first?.role, "Mara")
        XCTAssertEqual(decoded.taglines, ["Light travels."])
        XCTAssertEqual(decoded.studios?.first?.name, "Zedtel Pictures")
        XCTAssertEqual(decoded.remoteTrailers?.first?.url, "https://example.com/t")
        let person = try XCTUnwrap(decoded.people?.first)
        XCTAssertEqual(api.personImageURL(person)?.path, "/Items/p1/Images/Primary")
        XCTAssertNil(api.personImageURL(decoded.people![1]), "no photo, no URL")
    }

    func testBrowsePagingSortAndFilters() async throws {
        let first = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], sortBy: ["SortName"], limit: 1, startIndex: 0))
        XCTAssertEqual(first.totalRecordCount, 2)
        XCTAssertEqual(first.items.map(\.name), ["Neon Harvest (2025)"])
        let second = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], sortBy: ["SortName"], limit: 1, startIndex: 1))
        XCTAssertEqual(second.items.map(\.name), ["Polyglot (2024)"])

        let newest = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], sortBy: ["PremiereDate", "ProductionYear", "SortName"],
                                                       sortOrder: "Descending"))
        XCTAssertEqual(newest.items.first?.productionYear, 2025)

        let neon = try XCTUnwrap(first.items.first)
        try await api.setPlayed(neon.id, true)
        let unwatched = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], isPlayed: false))
        try await api.setPlayed(neon.id, false)
        XCTAssertEqual(unwatched.items.map(\.name), ["Polyglot (2024)"])

        let genres = try await api.genres(includeItemTypes: ["Movie"])
        if let genre = genres.first {
            let filtered = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], genres: [genre]))
            XCTAssertTrue(filtered.items.allSatisfy { $0.genres?.contains(genre) == true })
        }
        let none = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"], genres: ["No Such Genre"]))
        XCTAssertEqual(none.totalRecordCount, 0)
    }

    func testStreamingLimitConvertsLargerFiles() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Neon Harvest") })
        var limited = api!
        limited.maxStreamingBitrate = JellyfinQuality.kbps720.bitrate
        let stream = try await limited.stream(for: movie)
        XCTAssertEqual(stream.method, .transcode, "a file over the limit is converted down")
        let query = URLComponents(url: stream.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let video = try XCTUnwrap(query.first { $0.name == "VideoBitrate" }?.value.flatMap { Int($0) })
        XCTAssertLessThanOrEqual(video, JellyfinQuality.kbps720.bitrate)
    }

    func testDirectPlayFileSwitchesToConvertedStreamForSubtitles() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first { $0.name.hasPrefix("Neon Harvest") })
        let stream = try await api.stream(for: movie)
        XCTAssertEqual(stream.method, .directPlay)
        let converted = try await api.stream(stream, audioIndex: stream.audioIndex, subtitleIndex: nil)
        XCTAssertEqual(converted.method, .transcode, "track changes go through the server's HLS")
        XCTAssertTrue(converted.url.path.hasSuffix("master.m3u8"))
    }

    func testAudioStreams() async throws {
        let tracks = try await api.items(JellyfinQuery(includeItemTypes: ["Audio"]))
        let track = try XCTUnwrap(tracks.items.first)
        let stream = try await api.stream(for: track)
        XCTAssertTrue(stream.url.absoluteString.contains("/Audio/\(track.id)/stream"))
        let (data, response) = try await URLSession.shared.data(from: stream.url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(data.prefix(3), Data("ID3".utf8), "the MP3 itself")
    }

    func testQuickConnect() async throws {
        let enabled = try await api.quickConnectEnabled()
        XCTAssertTrue(enabled)
        var newDevice = api!
        newDevice.token = nil
        newDevice.userID = nil
        newDevice.deviceID = "quick-connect-\(UUID().uuidString.prefix(6))"
        let request = try await newDevice.initiateQuickConnect()
        XCTAssertEqual(request.code.count, 6)
        let before = try await newDevice.quickConnectState(secret: request.secret)
        XCTAssertFalse(before.authenticated)
        try await api.authorizeQuickConnect(code: request.code) // approved from the signed-in device
        let after = try await newDevice.quickConnectState(secret: request.secret)
        XCTAssertTrue(after.authenticated)
        let auth = try await newDevice.authenticate(quickConnectSecret: request.secret)
        XCTAssertEqual(auth.user.name, "alex")
    }

    func testNextEpisodeFavoritesAndSegments() async throws {
        let page = try await api.items(JellyfinQuery(includeItemTypes: ["Episode"], sortBy: ["ParentIndexNumber", "IndexNumber"]))
        let next = try await api.nextEpisode(after: page.items[0])
        XCTAssertEqual(next?.episodeLabel, "S2 E6")
        let last = try await api.nextEpisode(after: page.items[1])
        XCTAssertNil(last, "the last episode has no next")

        let segments = try await api.mediaSegments(itemID: page.items[0].id)
        XCTAssertTrue(segments.isEmpty, "no segment plugin on the test server")

        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first)
        try await api.setFavorite(movie.id, true)
        let favorites = try await api.items(JellyfinQuery(includeItemTypes: ["Movie", "Series"], isFavorite: true))
        XCTAssertEqual(favorites.items.map(\.id), [movie.id])
        try await api.setFavorite(movie.id, false)
        let none = try await api.items(JellyfinQuery(includeItemTypes: ["Movie", "Series"], isFavorite: true))
        XCTAssertTrue(none.items.isEmpty)
    }

    func testPosterImage() async throws {
        let movies = try await api.items(JellyfinQuery(includeItemTypes: ["Movie"]))
        let movie = try XCTUnwrap(movies.items.first)
        let url = try XCTUnwrap(api.posterURL(movie), "Jellyfin extracts a frame as the poster")
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertGreaterThan(data.count, 1000)
    }
}

final class ServerExitTests: XCTestCase {
    func testRelayURLEncodesStrictly() throws {
        let api = TransfuseAPI(baseURL: URL(string: "http://dvr.local:8000")!, token: "t+k/1")
        let upstream = URL(string: "https://cdn.example.com/live.m3u8?sig=a+b/c==&x=1")!
        let relay = api.relayURL(upstream, exit: "us")
        XCTAssertEqual(relay.path, "/api/v1/relay")
        let query = try XCTUnwrap(relay.query)
        XCTAssertFalse(query.contains("+"), "a + would reach the server as a space")
        let items = try XCTUnwrap(URLComponents(url: relay, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "url" }?.value, upstream.absoluteString)
        XCTAssertEqual(items.first { $0.name == "exit" }?.value, "us")
        XCTAssertEqual(items.first { $0.name == "token" }?.value, "t+k/1")
    }

    func testExitDecodingAndFlags() throws {
        let json = #"[{"id":"a","name":"New York","country":"US","kind":"wireguard","endpoint":"us1:51820"},{"id":"b","name":"Somewhere","kind":"http"}]"#
        let exits = try JSONDecoder().decode([ServerExit].self, from: Data(json.utf8))
        XCTAssertEqual(exits.map(\.flag), ["🇺🇸", "🌐"])
        XCTAssertEqual(exits.map(\.kindLabel), ["WireGuard", "HTTP proxy"])
        let channel = try JSONDecoder().decode(ServerChannel.self, from: Data(#"{"id":"c","name":"CBS","exit":"a"}"#.utf8))
        XCTAssertEqual(channel.exit, "a")
        let status = try JSONDecoder().decode(ServerStatus.self, from: Data(#"{"name":"vm","product":"Diffuse","version":"0.1","passwordRequired":false,"signedIn":true,"vpnExits":true,"exits":2}"#.utf8))
        XCTAssertEqual(status.vpnExits, true)
        XCTAssertEqual(status.exits, 2)
    }
}

/// The app's client against a running Diffuse with a VPN exit to test through:
/// TRANSFUSE_TEST_SERVER=http://127.0.0.1:8124 TRANSFUSE_TEST_PASSWORD=pw
/// TRANSFUSE_TEST_PROXY=http://127.0.0.1:18888 (a forward proxy that serves tv.example.com).
final class ServerExitIntegrationTests: XCTestCase {
    func testExitsChannelRoutingAndRelay() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["TRANSFUSE_TEST_SERVER"], let base = TransfuseAPI.normalise(address),
              let proxy = env["TRANSFUSE_TEST_PROXY"] else { throw XCTSkip("Set TRANSFUSE_TEST_SERVER and TRANSFUSE_TEST_PROXY") }
        var api = TransfuseAPI(baseURL: base)
        api.token = try await api.login(password: env["TRANSFUSE_TEST_PASSWORD"] ?? "", client: "Checks")
        let status = try await api.status()
        XCTAssertEqual(status.vpnExits, true)

        let exit = try await api.createExit(NewServerExit(name: "Checks US \(UUID().uuidString.prefix(4))", country: "US", kind: "http",
                                                          wireguard: nil, proxyUrl: proxy))
        do {
            XCTAssertEqual(exit.flag, "🇺🇸")
            XCTAssertEqual(exit.endpoint, URL(string: proxy)?.host.map { "\($0):\(URL(string: proxy)!.port!)" })
            let listed = try await api.exits()
            XCTAssertTrue(listed.contains(exit))

            let all = try await api.channels()
            let channel = try XCTUnwrap(all.first { $0.name == "Geo TV" }, "import a Geo TV channel at http://tv.example.com/live.m3u8")
            try await api.setExit(exit.id, forChannels: [channel.id])
            let routed = try await api.channels().first { $0.id == channel.id }
            XCTAssertEqual(routed?.exit, exit.id)

            // The relay a player would open: playlist rewritten, segment through the exit.
            let relay = api.relayURL(URL(string: "http://tv.example.com/live.m3u8")!, exit: exit.id)
            let (playlist, response) = try await URLSession.shared.data(from: relay)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            let text = String(decoding: playlist, as: UTF8.self)
            let segmentLine = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("relay?") }, text)
            let segmentURL = try XCTUnwrap(URL(string: String(segmentLine), relativeTo: relay)?.absoluteURL)
            let (segment, _) = try await URLSession.shared.data(from: segmentURL)
            XCTAssertEqual(String(decoding: segment, as: UTF8.self), "TSDATA")

            try await api.setExit(nil, forChannels: [channel.id])
            let direct = try await api.channels().first { $0.id == channel.id }
            XCTAssertNil(direct?.exit)
        } catch {
            try? await api.deleteExit(exit.id)
            throw error
        }
        try await api.deleteExit(exit.id)
        let after = try await api.exits()
        XCTAssertFalse(after.contains { $0.id == exit.id })
    }
}
