import Foundation
import XCTest
@testable import TransfuseAPI

final class RadioStreamsTests: XCTestCase {
    func testPLS() {
        let pls = """
        [playlist]
        NumberOfEntries=2
        File2=http://backup.harbour.fm:8000/live
        Title2=Harbour FM (backup)
        file1 = https://stream.harbour.fm/live.mp3
        Title1=Harbour FM
        Length1=-1
        Version=2
        """
        let entries = RadioStreams.parsePLS(pls)
        XCTAssertEqual(entries.map(\.url.absoluteString), ["https://stream.harbour.fm/live.mp3", "http://backup.harbour.fm:8000/live"], "ordered by number")
        XCTAssertEqual(entries.first?.title, "Harbour FM")
    }

    func testM3UAndHLS() {
        let m3u = "#EXTM3U\r\n#EXTINF:-1,Coastal Jazz\r\nhttp://jazz.example.net:8000/stream\r\n# comment\r\nnot a url\r\n"
        let entries = RadioStreams.parseM3U(m3u)
        XCTAssertEqual(entries.map(\.url.absoluteString), ["http://jazz.example.net:8000/stream"])
        XCTAssertEqual(entries.first?.title, "Coastal Jazz")
        XCTAssertTrue(RadioStreams.isHLS("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow.m3u8\n"))
        XCTAssertFalse(RadioStreams.isHLS(m3u))
        XCTAssertTrue(RadioStreams.isPlaylistLink(URL(string: "http://x.example/listen.pls")!))
        XCTAssertTrue(RadioStreams.isPlaylistLink(URL(string: "http://x.example/tune.M3U")!))
        XCTAssertFalse(RadioStreams.isPlaylistLink(URL(string: "http://x.example/live.m3u8")!), "HLS plays as is")
        XCTAssertFalse(RadioStreams.isPlaylistLink(URL(string: "http://x.example:8000/stream")!))
        XCTAssertTrue(RadioStreams.isPlaylistLink(URL(string: "http://x.example/tune")!, contentType: "audio/x-scpls"))
    }

    func testLinks() {
        XCTAssertEqual(RadioLibrary.link(from: " stream.harbour.fm/live ")?.absoluteString, "http://stream.harbour.fm/live")
        XCTAssertEqual(RadioLibrary.link(from: "192.168.1.20:8000/radio")?.absoluteString, "http://192.168.1.20:8000/radio")
        XCTAssertNil(RadioLibrary.link(from: "not a link"))
        XCTAssertNil(RadioLibrary.link(from: "ftp://example.com/x"))
    }
}

@MainActor
final class RadioLibraryTests: XCTestCase {
    private let files: [String: String] = [
        "http://harbour.fm/listen.pls": "[playlist]\nFile1=http://harbour.fm/tune.m3u\nTitle1=Harbour FM\nNumberOfEntries=1\n",
        "http://harbour.fm/tune.m3u": "#EXTM3U\n#EXTINF:-1,Harbour FM Live\nhttps://cdn.harbour.fm/live.aac\n",
        "http://empty.fm/listen.pls": "[playlist]\nNumberOfEntries=0\n",
        "https://bbc.example/hls.m3u": "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-STREAM-INF:BANDWIDTH=96000\nlow.m3u8\n",
    ]

    private func library(_ suite: String) throws -> (RadioLibrary, UserDefaults) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let files = self.files
        let library = RadioLibrary(defaults: defaults) { url in
            // A relayed URL is fetched as its target; the relay rewrites M3U entries like the server.
            if url.path.hasSuffix("/api/v1/relay"), let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value, let body = files[target] {
                if body.hasPrefix("#EXTM3U") && !body.contains("#EXT-X-") {
                    return Data(body.split(separator: "\n").map { line in
                        line.hasPrefix("http") ? "https://dvr.local/api/v1/relay?exit=us&url=\(line)" : String(line)
                    }.joined(separator: "\n").utf8)
                }
                return Data(body.utf8)
            }
            guard let body = files[url.absoluteString] else { throw PodcastError.http(404) }
            return Data(body.utf8)
        }
        return (library, defaults)
    }

    func testAddResolveAndPersist() async throws {
        let suite = "radio-\(UUID().uuidString)"
        let (library, defaults) = try library(suite)
        let station = try await library.add(name: "", address: "harbour.fm/listen.pls", genre: "Folk")
        XCTAssertEqual(station.name, "Harbour FM", "named from the playlist")
        XCTAssertEqual(station.streamURL.absoluteString, "http://harbour.fm/listen.pls", "the link is kept as entered")
        let resolved = try await library.resolve(station)
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.harbour.fm/live.aac", "pls → m3u → stream")

        let direct = try await library.add(name: "Jazz", address: "http://jazz.example.net:8000/stream")
        let directURL = try await library.resolve(direct).url
        XCTAssertEqual(directURL, direct.streamURL)
        let hls = try await library.add(name: "BBC", address: "https://bbc.example/hls.m3u")
        let hlsURL = try await library.resolve(hls).url
        XCTAssertEqual(hlsURL.absoluteString, "https://bbc.example/hls.m3u", "an HLS playlist plays as is")

        do {
            try await library.add(name: "", address: "http://empty.fm/listen.pls")
            XCTFail("empty playlist added")
        } catch {
            XCTAssertEqual(error as? RadioError, .emptyPlaylist)
        }
        do {
            try await library.add(name: "", address: "nope nope")
            XCTFail("bad link added")
        } catch {
            XCTAssertEqual(error as? RadioError, .notALink)
        }

        library.move(from: [2], to: 0)
        XCTAssertEqual(library.stations.map(\.name), ["BBC", "Harbour FM", "Jazz"])
        let relaunched = RadioLibrary(defaults: defaults)
        XCTAssertEqual(relaunched.stations.map(\.name), ["BBC", "Harbour FM", "Jazz"])
        XCTAssertEqual(relaunched.stations[1].genre, "Folk")
        relaunched.delete(relaunched.stations[0])
        XCTAssertEqual(RadioLibrary(defaults: defaults).stations.count, 2)
        defaults.removePersistentDomain(forName: suite)
    }

    func testRoutedStationsGoThroughTheRelayOnly() async throws {
        let suite = "radio-routes-\(UUID().uuidString)"
        let (library, defaults) = try library(suite)
        var station = try await library.add(name: "Harbour", address: "http://harbour.fm/listen.pls")
        library.setExit("us", for: station)
        station = library.stations[0]
        XCTAssertEqual(station.exit, "us")

        do {
            _ = try await library.resolve(station)
            XCTFail("played without the VPN")
        } catch {
            XCTAssertEqual(error as? RadioError, .exitUnavailable)
        }

        library.relay = { url, exit in
            var parts = URLComponents(string: "https://dvr.local/api/v1/relay")!
            parts.queryItems = [URLQueryItem(name: "exit", value: exit), URLQueryItem(name: "url", value: url.absoluteString)]
            return parts.url
        }
        let resolved = try await library.resolve(station)
        // .pls (not rewritten by the relay) → its m3u fetched through the relay → entries already relayed.
        XCTAssertEqual(resolved.url.absoluteString, "https://dvr.local/api/v1/relay?exit=us&url=https://cdn.harbour.fm/live.aac")

        let direct = try await library.add(name: "Jazz", address: "http://jazz.example.net:8000/stream", exit: "us")
        let routedDirect = try await library.resolve(direct)
        XCTAssertTrue(routedDirect.url.absoluteString.hasPrefix("https://dvr.local/api/v1/relay?exit=us&url=http://jazz.example.net:8000/stream"),
                      routedDirect.url.absoluteString)
        defaults.removePersistentDomain(forName: suite)
    }
}
