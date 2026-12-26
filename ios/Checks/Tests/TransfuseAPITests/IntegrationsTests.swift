import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TransfuseAPI

/// Answers requests from a handler and records them, so the clients can be checked without
/// real keys or the network.
final class MockHTTP: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body = Data()
        var headers: [String: String] = ["Content-Type": "application/json"]
        static func json(_ text: String, status: Int = 200) -> Reply { Reply(status: status, body: Data(text.utf8)) }
    }

    nonisolated(unsafe) static var handler: (URLRequest, Data) -> Reply = { _, _ in Reply(status: 404) }
    nonisolated(unsafe) static var requests: [(URLRequest, Data)] = []
    static let lock = NSLock()

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockHTTP.self]
        return URLSession(configuration: configuration)
    }

    static func reset(_ handler: @escaping (URLRequest, Data) -> Reply) {
        lock.lock()
        defer { lock.unlock() }
        self.handler = handler
        requests = []
    }

    static var recorded: [(URLRequest, Data)] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        Self.lock.lock()
        Self.requests.append((request, body))
        let handler = Self.handler
        Self.lock.unlock()
        let reply = handler(request, body)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func json(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

final class TraktTests: XCTestCase {
    func testDeviceSignInRequestsAndPolling() async throws {
        var polls = 0
        MockHTTP.reset { request, _ in
            switch request.url!.path {
            case "/oauth/device/code":
                return .json(#"{"device_code":"d3v1c3","user_code":"5055CC52","verification_url":"https://trakt.tv/activate","expires_in":600,"interval":5}"#)
            case "/oauth/device/token":
                polls += 1
                switch polls {
                case 1: return .json("", status: 400)
                case 2: return .json("", status: 429)
                default:
                    return .json(#"{"access_token":"acc","token_type":"bearer","expires_in":86400,"refresh_token":"ref","scope":"public","created_at":1760000000}"#)
                }
            default: return .json("", status: 404)
            }
        }
        let api = TraktAPI(clientID: "client-id", clientSecret: "secret", session: MockHTTP.session())
        let code = try await api.deviceCode()
        XCTAssertEqual(code, TraktDeviceCode(deviceCode: "d3v1c3", userCode: "5055CC52", verificationUrl: "https://trakt.tv/activate", expiresIn: 600, interval: 5))
        let first = MockHTTP.recorded[0]
        XCTAssertEqual(first.0.value(forHTTPHeaderField: "trakt-api-key"), "client-id")
        XCTAssertEqual(first.0.value(forHTTPHeaderField: "trakt-api-version"), "2")
        XCTAssertEqual(first.0.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(json(first.1)["client_id"] as? String, "client-id")

        let pending = try await api.pollDeviceToken(code.deviceCode)
        XCTAssertEqual(pending, .pending)
        let slow = try await api.pollDeviceToken(code.deviceCode)
        XCTAssertEqual(slow, .slowDown)
        guard case .authorized(let tokens) = try await api.pollDeviceToken(code.deviceCode) else { return XCTFail("not authorized") }
        XCTAssertEqual(tokens.accessToken, "acc")
        XCTAssertEqual(tokens.expiresAt, Date(timeIntervalSince1970: 1_760_086_400))
        XCTAssertTrue(tokens.needsRefresh(at: Date(timeIntervalSince1970: 1_760_086_000)))
        XCTAssertFalse(tokens.needsRefresh(at: Date(timeIntervalSince1970: 1_760_000_100)))
        let poll = json(MockHTTP.recorded.last!.1)
        XCTAssertEqual(poll["code"] as? String, "d3v1c3")
        XCTAssertEqual(poll["client_secret"] as? String, "secret")

        for (status, words) in [(404, "recognise"), (409, "already used"), (410, "expired"), (418, "declined")] {
            MockHTTP.reset { _, _ in .json("", status: status) }
            do {
                _ = try await api.pollDeviceToken("x")
                XCTFail("\(status) should end sign-in")
            } catch let error as ServerError {
                XCTAssertTrue(error.message.contains(words), error.message)
            }
        }
    }

    func testRefreshScrobbleAndHistory() async throws {
        MockHTTP.reset { request, _ in
            switch request.url!.path {
            case "/oauth/token":
                return .json(#"{"access_token":"new","refresh_token":"ref2","expires_in":86400,"created_at":1760000000}"#)
            case "/scrobble/start":
                return .json(#"{"id":0,"action":"start","progress":12.5,"sharing":{},"episode":{}}"#, status: 201)
            case "/scrobble/stop":
                return .json("", status: 409) // just scrobbled
            case "/sync/history":
                if request.httpMethod == "POST" { return .json(#"{"added":{"episodes":1}}"#, status: 201) }
                return .json(#"[{"id":1982346,"watched_at":"2026-10-11T09:28:53.000Z","action":"scrobble","type":"episode","episode":{"season":2,"number":1,"title":"Pawnee"},"show":{"title":"Parks and Recreation","year":2009}},{"id":5,"watched_at":"2026-10-10T20:00:00Z","action":"watch","type":"movie","movie":{"title":"TRON: Legacy","year":2010}}]"#)
            default: return .json("", status: 404)
            }
        }
        var api = TraktAPI(clientID: "client-id", clientSecret: "secret", accessToken: "acc", session: MockHTTP.session())
        let fresh = try await api.refresh("ref")
        XCTAssertEqual(fresh.refreshToken, "ref2")
        let refreshBody = json(MockHTTP.recorded[0].1)
        XCTAssertEqual(refreshBody["grant_type"] as? String, "refresh_token")
        XCTAssertEqual(refreshBody["redirect_uri"] as? String, "urn:ietf:wg:oauth:2.0:oob")
        api.accessToken = fresh.accessToken

        let item = TraktItem.episode(show: TraktIDs(tvdb: 81189), title: "Breaking Bad", season: 1, number: 1)
        let started = try await api.scrobble(.start, item: item, progress: 0.125)
        XCTAssertEqual(started?.action, "start")
        let (request, body) = MockHTTP.recorded.last!
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer new")
        let sent = json(body)
        XCTAssertEqual(sent["progress"] as? Double, 12.5)
        XCTAssertEqual((sent["show"] as? [String: Any]).flatMap { $0["ids"] as? [String: Any] }?["tvdb"] as? Int, 81189)
        XCTAssertEqual((sent["episode"] as? [String: Any])?["number"] as? Int, 1)
        let duplicate = try await api.scrobble(.stop, item: item, progress: 0.95)
        XCTAssertNil(duplicate, "409 means it was just scrobbled")

        try await api.addToHistory(item, watchedAt: Date(timeIntervalSince1970: 0))
        let history = json(MockHTTP.recorded.last!.1)
        let show = (history["shows"] as? [[String: Any]])?.first
        XCTAssertEqual(((show?["seasons"] as? [[String: Any]])?.first?["number"]) as? Int, 1)
        XCTAssertEqual(show?["watched_at"] as? String, "1970-01-01T00:00:00Z")

        let recent = try await api.history()
        XCTAssertEqual(recent.map(\.title), ["Parks and Recreation · S2 E1", "TRON: Legacy"])
        XCTAssertEqual(recent.first?.watchedAt.timeIntervalSince1970 ?? 0, 1_791_710_933, accuracy: 1) // 2026-10-11T09:28:53Z
    }

    func testIdentityToTraktItems() {
        let movie = MediaIdentity(isEpisode: false, title: "Heat", year: 1995, imdb: "tt0113277", tmdb: 949)
        XCTAssertEqual(movie.traktItem?.json["movie"].flatMap { ($0 as? [String: Any])?["title"] as? String }, "Heat")
        let episode = MediaIdentity(isEpisode: true, title: "The Late Brief", tvdb: 9_000_001)
        XCTAssertEqual(((episode.traktItem?.json["episode"] as? [String: Any])?["ids"] as? [String: Any])?["tvdb"] as? Int, 9_000_001)
        let byNumber = MediaIdentity(isEpisode: true, title: "Show", showTVDB: 42, season: 3, episode: 7)
        XCTAssertEqual(byNumber.traktItem?.showEpisode?.number, 7)
        XCTAssertNil(MediaIdentity(isEpisode: true, title: "Unknown").traktItem, "nothing to identify it by")
    }

    @MainActor
    func testConnectionNeedsKeys() async {
        APIKeys.set(nil, for: .traktClientID)
        APIKeys.set(nil, for: .traktClientSecret)
        let connection = TraktConnection(defaults: UserDefaults(suiteName: "trakt-test-\(UUID())")!)
        if ProcessInfo.processInfo.environment["TRAKT_CLIENT_ID"] == nil {
            XCTAssertEqual(connection.state, .needsKeys)
        }
        APIKeys.set("id", for: .traktClientID)
        APIKeys.set("secret", for: .traktClientSecret)
        connection.updateState()
        XCTAssertEqual(connection.state, .signedOut)
        XCTAssertTrue(APIKeys.isEntered(.traktClientID))
        APIKeys.set("", for: .traktClientID)
        APIKeys.set(nil, for: .traktClientSecret)
        XCTAssertFalse(APIKeys.isEntered(.traktClientID))
    }
}

final class TVDBTests: XCTestCase {
    func testLoginSearchAndEpisodeByAirDate() async throws {
        var logins = 0
        MockHTTP.reset { request, body in
            switch request.url!.path {
            case "/v4/login":
                logins += 1
                let sent = json(body)
                guard sent["apikey"] as? String == "tvdb-key", sent["pin"] == nil else { return .json("", status: 401) }
                return .json(#"{"status":"success","data":{"token":"jwt-\#(logins)"}}"#)
            case "/v4/search":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer jwt-1")
                return .json(#"{"status":"success","data":[{"tvdb_id":"81189","name":"Breaking Bad","type":"series","year":"2008","image_url":"https://artworks.thetvdb.com/banners/posters/81189-10.jpg","overview":"A chemistry teacher…","remote_ids":[{"id":"tt0903747","type":2,"sourceName":"IMDB"}]}]}"#)
            case "/v4/series/81189/episodes/default":
                XCTAssertTrue(request.url!.query!.contains("airDate=2008-01-20"))
                return .json(#"{"status":"success","data":{"series":{"id":81189,"name":"Breaking Bad"},"episodes":[{"id":349232,"seriesId":81189,"name":"Pilot","aired":"2008-01-20","seasonNumber":1,"number":1,"overview":"Walter White…","image":"https://artworks.thetvdb.com/banners/episodes/81189/349232.jpg","runtime":58}]}}"#)
            default: return .json("", status: 404)
            }
        }
        let client = TVDBClient(apiKey: "tvdb-key", session: MockHTTP.session(), base: URL(string: "https://api4.thetvdb.com/v4")!)
        let results = try await client.search("Breaking Bad")
        XCTAssertEqual(results.first?.id, 81189)
        XCTAssertEqual(results.first?.imdbID, "tt0903747")
        let episode = try await client.episode(seriesID: 81189, airDate: "2008-01-20")
        XCTAssertEqual(episode?.name, "Pilot")
        XCTAssertEqual(episode?.seasonNumber, 1)
        XCTAssertEqual(logins, 1, "the token is reused")

        let match = TVDBMatch(seriesID: 81189, seriesName: "Breaking Bad", imdbID: "tt0903747", episodeID: 349232, episodeName: "Pilot", season: 1, episode: 1)
        XCTAssertEqual(match.episodeLabel, "S1 E1 · Pilot")
        XCTAssertEqual((match.traktItem.json["episode"] as? [String: Any]).flatMap { $0["ids"] as? [String: Any] }?["tvdb"] as? Int, 349232)
        XCTAssertEqual(match.identity.subtitleQuery.queryItems.map(\.name), ["episode_number", "parent_imdb_id", "season_number", "type"])
    }

    func testWrongKeyAndTitles() async {
        MockHTTP.reset { _, _ in .json("", status: 401) }
        let client = TVDBClient(apiKey: "nope", session: MockHTTP.session())
        do {
            _ = try await client.search("x")
            XCTFail("a bad key should fail")
        } catch let error as ServerError {
            XCTAssertEqual(error.status, 401)
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(TVDBMetadata.cleanTitle("The Late Brief (New)"), "The Late Brief")
        XCTAssertEqual(TVDBMetadata.cleanTitle("Harbor Nights S02E05"), "Harbor Nights")
        XCTAssertEqual(TVDBMetadata.cleanTitle("Hockey Night - Live"), "Hockey Night")
        let toronto = TimeZone(identifier: "America/Toronto")!
        // 01:30 UTC on the 21st is still the evening of the 20th in Toronto.
        XCTAssertEqual(TVDBMetadata.day(Date(timeIntervalSince1970: 1_200_879_000), timeZone: toronto), "2008-01-20")
    }
}

final class OpenSubtitlesTests: XCTestCase {
    func testQueryFollowsTheAPIsRules() {
        let q = SubtitleQuery(query: "The Office", parentImdbID: "tt0386676", season: 2, episode: 1, languages: ["FR", "en"])
        XCTAssertEqual(q.queryItems.map { "\($0.name)=\($0.value!)" },
                       ["episode_number=1", "languages=en,fr", "parent_imdb_id=386676", "query=the office", "season_number=2"])
        XCTAssertEqual(SubtitleQuery.bareIMDb("tt0000001"), "1")
        XCTAssertNil(SubtitleQuery.bareIMDb("tt"))
        XCTAssertEqual(MediaIdentity(isEpisode: false, title: "Heat", imdb: "tt0113277", tmdb: 949).subtitleQuery.queryItems.map(\.name), ["imdb_id", "type"])
        XCTAssertEqual(MediaIdentity(isEpisode: false, title: "Heat", year: 1995).subtitleQuery.query, "Heat 1995")
    }

    func testSearchLoginAndDownload() async throws {
        let srt = "1\r\n00:00:01,000 --> 00:00:03,500\r\n<i>Hello</i>\r\nthere.\r\n\r\n2\r\n00:00:04,000 --> 00:00:05,000\r\n{\\an8}Up top\r\n"
        MockHTTP.reset { request, body in
            if request.url!.path.hasPrefix("/api/v1/") {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Api-Key"), "os-key")
                XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Transfuse v1.0")
            } else {
                XCTAssertNil(request.value(forHTTPHeaderField: "Api-Key"), "the file link doesn't need the key")
            }
            switch request.url!.path {
            case "/api/v1/subtitles":
                return .json(#"{"total_count":2,"data":[{"id":"9000","type":"subtitle","attributes":{"language":"en","download_count":697844,"hearing_impaired":false,"fps":23.976,"from_trusted":true,"ai_translated":false,"machine_translated":false,"release":"Heat.1995.1080p.BluRay","uploader":{"name":"admin","rank":"administrator"},"files":[{"file_id":1923552,"cd_number":1,"file_name":"Heat.1995.srt"}]}},{"id":"9001","type":"subtitle","attributes":{"language":"fr","download_count":10,"machine_translated":true,"files":[{"file_id":7}]}}]}"#)
            case "/api/v1/login":
                XCTAssertEqual(json(body)["username"] as? String, "alex")
                return .json(#"{"user":{"allowed_downloads":20,"level":"Sub leecher","user_id":66,"vip":false},"base_url":"api.opensubtitles.com","token":"os-jwt","status":200}"#)
            case "/api/v1/download":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer os-jwt")
                XCTAssertEqual(json(body)["file_id"] as? Int, 1923552)
                return .json(#"{"link":"https://www.opensubtitles.com/download/abc/subfile/Heat.1995.srt","file_name":"Heat.1995.srt","requests":3,"remaining":17,"message":"Your quota will be renewed in 07 hours","reset_time":"07 hours"}"#)
            case "/download/abc/subfile/Heat.1995.srt":
                return MockHTTP.Reply(status: 200, body: Data(srt.utf8), headers: [:])
            default: return .json(#"{"message":"nope"}"#, status: 404)
            }
        }
        var api = OpenSubtitlesAPI(apiKey: "os-key", session: MockHTTP.session())
        let results = try await api.search(SubtitleQuery(imdbID: "tt0113277", languages: ["en"]))
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].fileID, 1923552)
        XCTAssertEqual(results[0].release, "Heat.1995.1080p.BluRay")
        XCTAssertTrue(results[1].isMachineMade)
        XCTAssertEqual(MockHTTP.recorded[0].0.url!.query, "imdb_id=113277&languages=en")

        let login = try await api.login(username: "alex", password: "pw")
        XCTAssertEqual(login.user?.allowedDownloads, 20)
        api.token = login.token
        let download = try await api.download(fileID: 1923552)
        XCTAssertEqual(download.remaining, 17)
        let cues = SubtitleFile.parse(try await api.fetch(download.link))
        XCTAssertEqual(cues, [SubtitleCue(start: 1, end: 3.5, text: "Hello\nthere."), SubtitleCue(start: 4, end: 5, text: "Up top")])
    }

    func testSubtitleFiles() {
        let vtt = "WEBVTT\n\nNOTE made by hand\n\n00:01.000 --> 00:02.000 align:start\n<v Sam>Hi\n\n00:01.500 --> 00:04.000\nOverlap\n\n00:10.000 --> 00:09.000\nBackwards\n"
        let cues = SubtitleFile.parse(Data(vtt.utf8))
        XCTAssertEqual(cues.map(\.text), ["Hi", "Overlap"])
        XCTAssertEqual(SubtitleFile.cue(at: 1.2, in: cues)?.text, "Hi")
        XCTAssertEqual(SubtitleFile.cue(at: 1.8, in: cues)?.text, "Overlap")
        XCTAssertEqual(SubtitleFile.cue(at: 3.0, in: cues)?.text, "Overlap")
        XCTAssertNil(SubtitleFile.cue(at: 4.5, in: cues))
        XCTAssertNil(SubtitleFile.cue(at: 0.5, in: cues))
        XCTAssertEqual(SubtitleFile.cue(at: 2.5, in: cues, offset: 1.4)?.text, "Hi", "a positive offset shows subtitles later")

        // Windows-1252 SRT ("café").
        var latin = Data("1\n00:00:01,000 --> 00:00:02,000\ncaf".utf8)
        latin.append(0xE9)
        latin.append(contentsOf: Array("\n".utf8))
        XCTAssertEqual(SubtitleFile.parse(latin).first?.text, "café")
    }
}
