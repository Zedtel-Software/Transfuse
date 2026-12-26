import Foundation
import XCTest
@testable import TransfuseAPI

private let feedURL = URL(string: "https://feeds.example.com/harbour")!

private let feedXML = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:content="http://purl.org/rss/1.0/modules/content/"
     xmlns:podcast="https://podcastindex.org/namespace/1.0">
  <channel>
    <title>Harbour Hours</title>
    <link>https://example.com/harbour</link>
    <description>Stories from the &amp; coast.</description>
    <itunes:author>Zedtel Audio</itunes:author>
    <itunes:type>serial</itunes:type>
    <itunes:image href="https://example.com/art.jpg"/>
    <image><url>https://example.com/rss-art.jpg</url><title>Harbour Hours</title><link>https://example.com</link></image>
    <itunes:category text="Society &amp; Culture"><itunes:category text="Documentary"/></itunes:category>
    <itunes:category text="History"/>
    <item>
      <title>The Frozen Sound</title>
      <guid isPermaLink="false">hh-112</guid>
      <pubDate>Tue, 06 Oct 2026 09:00:00 -0400</pubDate>
      <enclosure url="https://cdn.example.com/hh112.mp3" length="36000000" type="audio/mpeg"/>
      <itunes:duration>38:00</itunes:duration>
      <itunes:season>3</itunes:season>
      <itunes:episode>112</itunes:episode>
      <itunes:episodeType>full</itunes:episodeType>
      <itunes:image href="https://example.com/ep112.jpg"/>
      <description>Short</description>
      <content:encoded><![CDATA[<p>Ice <b>sings</b> at night.</p><ul><li>Guest: H. Sorenson</li></ul><p>Tom&#39;s letters &amp; more&#x2026;</p>]]></content:encoded>
      <podcast:chapters url="https://example.com/hh112-chapters.json" type="application/json+chapters"/>
      <podcast:transcript url="https://example.com/hh112.srt" type="application/x-subrip"/>
      <podcast:transcript url="https://example.com/hh112.vtt" type="text/vtt"/>
      <podcast:transcript url="https://example.com/hh112.html" type="text/html"/>
    </item>
    <item>
      <title>Trailer</title>
      <pubDate>Thu, 1 Oct 2026 08:00:00 GMT</pubDate>
      <enclosure url="https://cdn.example.com/trailer.m4a" type="audio/x-m4a"/>
      <itunes:duration>95</itunes:duration>
      <itunes:episodeType>trailer</itunes:episodeType>
    </item>
    <item>
      <title>Blog post without audio</title>
      <guid>post-1</guid>
    </item>
  </channel>
</rss>
"""

final class PodcastFeedTests: XCTestCase {
    func testParsesShowAndEpisodes() throws {
        let feed = try PodcastFeed.parse(Data(feedXML.utf8), feedURL: feedURL)
        XCTAssertEqual(feed.show.title, "Harbour Hours")
        XCTAssertEqual(feed.show.author, "Zedtel Audio")
        XCTAssertEqual(feed.show.summary, "Stories from the & coast.")
        XCTAssertEqual(feed.show.artwork?.absoluteString, "https://example.com/art.jpg", "itunes:image wins over <image>")
        XCTAssertEqual(feed.show.categories, ["Society & Culture", "History"], "top-level categories only")
        XCTAssertTrue(feed.show.isSerial)
        XCTAssertEqual(feed.show.link?.absoluteString, "https://example.com/harbour")

        XCTAssertEqual(feed.episodes.count, 2, "items without audio are skipped")
        let first = feed.episodes[0]
        XCTAssertEqual(first.id, "hh-112")
        XCTAssertEqual(first.title, "The Frozen Sound")
        XCTAssertEqual(first.audioURL.absoluteString, "https://cdn.example.com/hh112.mp3")
        XCTAssertEqual(first.mimeType, "audio/mpeg")
        XCTAssertEqual(first.duration, 2280)
        XCTAssertEqual(first.episodeLabel, "S3 E112")
        XCTAssertEqual(first.artwork?.absoluteString, "https://example.com/ep112.jpg")
        XCTAssertEqual(first.summary, "Ice sings at night.\n• Guest: H. Sorenson\nTom's letters & more…", "content:encoded as plain text")
        XCTAssertEqual(first.published, Date(timeIntervalSince1970: 1_791_291_600), "09:00 at -04:00")
        XCTAssertEqual(first.chaptersURL?.absoluteString, "https://example.com/hh112-chapters.json")
        XCTAssertEqual(first.transcripts.count, 3)
        XCTAssertEqual(first.bestTranscript?.type, "text/vtt", "a timed format, VTT over SRT")

        let trailer = feed.episodes[1]
        XCTAssertEqual(trailer.id, "https://cdn.example.com/trailer.m4a", "no guid: the enclosure URL")
        XCTAssertEqual(trailer.duration, 95)
        XCTAssertEqual(trailer.episodeType, "trailer")
        XCTAssertEqual(trailer.artwork?.absoluteString, "https://example.com/art.jpg", "falls back to the show's art")
        XCTAssertNotNil(trailer.published, "single-digit day and GMT")
        XCTAssertNil(trailer.bestTranscript)
    }

    func testRejectsNonFeeds() {
        XCTAssertThrowsError(try PodcastFeed.parse(Data("<html><body>Hi</body></html>".utf8), feedURL: feedURL)) {
            XCTAssertEqual($0 as? PodcastError, .notAFeed)
        }
        XCTAssertThrowsError(try PodcastFeed.parse(Data("not xml at all".utf8), feedURL: feedURL))
    }

    func testDurationsAndDates() {
        XCTAssertEqual(PodcastText.duration("1:02:03"), 3723)
        XCTAssertEqual(PodcastText.duration("62:03"), 3723)
        XCTAssertEqual(PodcastText.duration("3723"), 3723)
        XCTAssertEqual(PodcastText.duration("3723.5"), 3723.5)
        XCTAssertNil(PodcastText.duration("about an hour"))
        XCTAssertNil(PodcastText.duration("0"))
        XCTAssertNotNil(PodcastText.date("Mon, 05 Oct 2026 10:00:00 EST"))
        XCTAssertNotNil(PodcastText.date("5 Oct 2026 10:00:00 +0000"))
        XCTAssertNotNil(PodcastText.date("2026-10-05T10:00:00Z"))
        XCTAssertNil(PodcastText.date("yesterday"))
        XCTAssertEqual(PodcastText.plain("A &lt;b&gt; tag &#8212; &unknown; ok"), "A <b> tag — &unknown; ok")
    }

    /// The Podcasting 2.0 project's example feed, when downloaded (PODCAST_SAMPLE_FEED=path).
    func testPodcastIndexExampleFeed() throws {
        guard let path = ProcessInfo.processInfo.environment["PODCAST_SAMPLE_FEED"] else { throw XCTSkip("Set PODCAST_SAMPLE_FEED") }
        let feed = try PodcastFeed.parse(try Data(contentsOf: URL(fileURLWithPath: path)), feedURL: feedURL)
        XCTAssertEqual(feed.show.title, "Podcasting 2.0 Namespace Example")
        XCTAssertFalse(feed.episodes.isEmpty)
        XCTAssertTrue(feed.episodes.allSatisfy { $0.audioURL.scheme == "https" })
        XCTAssertTrue(feed.episodes.contains { $0.chaptersURL != nil })
        XCTAssertTrue(feed.episodes.contains { !$0.transcripts.isEmpty })
        print("example feed:", feed.show.title, feed.episodes.map { "\($0.title) \($0.duration ?? -1) \($0.published.map { "\($0)" } ?? "-")" })
    }
}

final class PodcastExtrasTests: XCTestCase {
    func testChapters() throws {
        let json = #"{"version":"1.2.0","chapters":[{"startTime":120.5,"title":"Interview"},{"startTime":0,"title":"Cold open","img":"https://e/x.jpg"},{"startTime":60,"title":"Ad","toc":false}]}"#
        let chapters = try JSONDecoder().decode(PodcastChapters.self, from: Data(json.utf8))
        XCTAssertEqual(chapters.visible.map(\.title), ["Cold open", "Interview"], "sorted, toc:false hidden")
        XCTAssertEqual(chapters.visible.first?.img, "https://e/x.jpg")
    }

    func testSRTTranscript() {
        let srt = """
        1
        00:00:01,000 --> 00:00:04,000
        HOST: Welcome back to Harbour Hours.

        2
        00:00:04,500 --> 00:00:07,000
        HOST: Today, the sound of ice.

        3
        00:01:02,250 --> 00:01:05,000
        SORENSON: It sings at night.
        """
        let cues = PodcastTranscript.parse(Data(srt.utf8), type: "application/x-subrip")
        XCTAssertEqual(cues.count, 2, "the host's two cues merge")
        XCTAssertEqual(cues[0], TranscriptCue(start: 1, speaker: "HOST", text: "Welcome back to Harbour Hours. Today, the sound of ice."))
        XCTAssertEqual(cues[1].start, 62.25)
        XCTAssertEqual(cues[1].speaker, "SORENSON")
    }

    func testVTTAndJSONTranscripts() {
        let vtt = """
        WEBVTT

        00:01.000 --> 00:03.000
        <v Mara Lund>The tide came in early.

        00:03.500 --> 00:06.000
        <v Ivo>And then <i>everything</i> went quiet.
        """
        let cues = PodcastTranscript.parse(Data(vtt.utf8), type: "text/vtt")
        XCTAssertEqual(cues.map(\.speaker), ["Mara Lund", "Ivo"])
        XCTAssertEqual(cues[1].text, "And then everything went quiet.")
        XCTAssertEqual(cues[1].start, 3.5)

        let json = #"{"version":"1.0.0","segments":[{"speaker":"Host","startTime":0.5,"endTime":2,"body":"Hello"},{"speaker":"Guest","startTime":2,"endTime":3,"body":"Hi"}]}"#
        let segments = PodcastTranscript.parse(Data(json.utf8), type: "application/json")
        XCTAssertEqual(segments.map(\.text), ["Hello", "Hi"])
        XCTAssertEqual(PodcastTranscript.timestamp("01:02:03,500"), 3723.5)
        XCTAssertNil(PodcastTranscript.timestamp("soon"))
    }

    func testDirectoryDecoding() throws {
        let search = #"{"resultCount":3,"results":[{"wrapperType":"track","kind":"podcast","collectionId":101,"collectionName":"Harbour Hours","artistName":"Zedtel Audio","feedUrl":"https://feeds.example.com/harbour","artworkUrl100":"https://a/100.jpg","artworkUrl600":"https://a/600.jpg","primaryGenreName":"Documentary","trackCount":112},{"collectionId":102,"collectionName":"Apple Only","artistName":"X"},{"collectionId":103,"collectionName":"Small Art","feedUrl":"https://f/2","artworkUrl100":"https://a/s100.jpg"}]}"#
        let results = try PodcastDirectory.decodeResults(Data(search.utf8))
        XCTAssertEqual(results.map(\.collectionName), ["Harbour Hours", "Small Art"], "shows without a feed are dropped")
        XCTAssertEqual(results[0].artwork?.absoluteString, "https://a/600.jpg")
        XCTAssertEqual(results[1].artwork?.absoluteString, "https://a/s100.jpg")
        let chart = #"{"feed":{"title":"Top Shows","results":[{"artistName":"A","id":"101","name":"Harbour Hours","kind":"podcasts","artworkUrl100":"https://a/1.jpg"},{"id":"555"}]}}"#
        XCTAssertEqual(PodcastDirectory.decodeChartIDs(Data(chart.utf8)), ["101", "555"])
        XCTAssertEqual(PodcastDirectory.decodeChartIDs(Data("{}".utf8)), [])
        XCTAssertEqual(PodcastDirectory(country: "CA").country, "ca")
    }

    func testFeedAddresses() {
        XCTAssertEqual(PodcastLibrary.feedURL(from: " feeds.example.com/show ")?.absoluteString, "https://feeds.example.com/show")
        XCTAssertEqual(PodcastLibrary.feedURL(from: "feed://example.com/rss")?.absoluteString, "https://example.com/rss")
        XCTAssertEqual(PodcastLibrary.feedURL(from: "http://example.com/rss")?.absoluteString, "http://example.com/rss")
        XCTAssertNil(PodcastLibrary.feedURL(from: "not a url"))
        XCTAssertNil(PodcastLibrary.feedURL(from: "localhost"))
    }
}

/// The library with an in-memory "network".
@MainActor
final class PodcastLibraryTests: XCTestCase {
    private func makeLibrary(_ feeds: [URL: String], suite: String = UUID().uuidString) throws -> (PodcastLibrary, UserDefaults, URL) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("podcasts-\(suite)")
        let library = PodcastLibrary(defaults: defaults, directory: directory) { url in
            guard let xml = feeds[url] else { throw PodcastError.http(404) }
            return Data(xml.utf8)
        }
        return (library, defaults, directory)
    }

    func testFollowRefreshProgressAndRelaunch() async throws {
        let suite = "podcast-library-\(UUID().uuidString)"
        let (library, defaults, directory) = try makeLibrary([feedURL: feedXML], suite: suite)
        let show = try await library.follow(address: "feeds.example.com/harbour")
        XCTAssertEqual(show.title, "Harbour Hours")
        XCTAssertTrue(library.isFollowing(feedURL))
        XCTAssertEqual(library.episodes(of: show).count, 2)
        XCTAssertEqual(library.latest().first?.title, "The Frozen Sound", "newest first")

        let episode = library.episodes(of: show)[0]
        library.saveProgress(episode, position: 600, duration: 2280)
        XCTAssertEqual(library.resumePosition(episode), 600)
        XCTAssertEqual(library.fraction(episode), 600 / 2280, accuracy: 0.001)
        XCTAssertEqual(library.inProgress.map(\.id), [episode.id])
        library.saveProgress(episode, position: 2265, duration: 2280)
        XCTAssertTrue(library.isPlayed(episode), "the last 30 s counts as finished")
        XCTAssertEqual(library.resumePosition(episode), 0)
        XCTAssertTrue(library.inProgress.isEmpty)
        library.setPlayed(episode, false)
        XCTAssertFalse(library.isPlayed(episode))

        let trailer = library.episodes(of: show)[1]
        library.saveProgress(trailer, position: 40, duration: nil)
        XCTAssertEqual(library.resumePosition(trailer), 40, "the feed's duration is used when the player has none")

        // Relaunch: shows, cached episodes and progress come back without the network.
        let relaunched = PodcastLibrary(defaults: defaults, directory: directory) { _ in throw PodcastError.http(503) }
        XCTAssertEqual(relaunched.shows.map(\.title), ["Harbour Hours"])
        XCTAssertEqual(relaunched.episodes(of: show).count, 2)
        XCTAssertEqual(relaunched.resumePosition(trailer), 40)
        await relaunched.refresh()
        XCTAssertNotNil(relaunched.failures[show.id], "a failed refresh is reported")
        XCTAssertEqual(relaunched.episodes(of: show).count, 2, "and keeps the cached episodes")

        relaunched.unfollow(show)
        XCTAssertTrue(relaunched.shows.isEmpty)
        XCTAssertTrue(relaunched.latest().isEmpty)
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    func testChaptersAndTranscriptForAnEpisode() async throws {
        let chapters = URL(string: "https://example.com/hh112-chapters.json")!
        let vtt = URL(string: "https://example.com/hh112.vtt")!
        let (library, _, _) = try makeLibrary([
            feedURL: feedXML,
            chapters: #"{"version":"1.2.0","chapters":[{"startTime":0,"title":"Cold open"},{"startTime":134,"title":"The Frozen Sound"}]}"#,
            vtt: "WEBVTT\n\n00:00:01.000 --> 00:00:03.000\n<v Host>Welcome back.\n",
        ])
        let show = try await library.follow(address: feedURL.absoluteString)
        let episodes = library.episodes(of: show)
        let loaded = try await library.chapters(for: episodes[0])
        XCTAssertEqual(loaded.map(\.title), ["Cold open", "The Frozen Sound"])
        let lines = try await library.transcript(for: episodes[0])
        XCTAssertEqual(lines, [TranscriptCue(start: 1, speaker: "Host", text: "Welcome back.")])
        let none = try await library.chapters(for: episodes[1])
        XCTAssertTrue(none.isEmpty, "the trailer has no chapters file")
    }

    func testFollowRejectsNonPodcasts() async throws {
        let page = URL(string: "https://example.com/blog")!
        let empty = URL(string: "https://example.com/empty")!
        let (library, _, _) = try makeLibrary([page: "<html></html>", empty: "<rss version=\"2.0\"><channel><title>Empty</title></channel></rss>"])
        do {
            try await library.follow(address: page.absoluteString)
            XCTFail("followed a web page")
        } catch {
            XCTAssertEqual(error as? PodcastError, .notAFeed)
        }
        do {
            try await library.follow(address: empty.absoluteString)
            XCTFail("followed a feed without episodes")
        } catch {
            XCTAssertEqual(error as? PodcastError, .noEpisodes)
        }
        XCTAssertTrue(library.shows.isEmpty)
    }

    func testOPMLRoundTrip() async throws {
        let second = URL(string: "https://feeds.example.com/other")!
        let otherXML = feedXML.replacingOccurrences(of: "Harbour Hours", with: "Other &amp; Co")
        let (library, _, _) = try makeLibrary([feedURL: feedXML, second: otherXML])
        let opml = """
        <?xml version="1.0"?><opml version="1.0"><head/><body><outline text="feeds">
        <outline type="rss" text="Harbour" xmlUrl="https://feeds.example.com/harbour"/>
        <outline type="rss" text="Other" xmlUrl="https://feeds.example.com/other"/>
        <outline type="rss" text="Gone" xmlUrl="https://feeds.example.com/gone"/>
        </outline></body></opml>
        """
        let result = await library.importOPML(Data(opml.utf8))
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(Set(library.shows.map(\.title)), ["Harbour Hours", "Other & Co"])
        let again = await library.importOPML(Data(opml.utf8))
        XCTAssertEqual(again.added, 0, "already followed")

        let exported = library.exportOPML()
        XCTAssertTrue(exported.contains("Other &amp; Co"))
        XCTAssertEqual(Set(PodcastLibrary.feedURLs(inOPML: Data(exported.utf8))), [feedURL, second])
    }
}

/// Shows routed through a VPN exit fetch and play via the server's relay, and never directly.
@MainActor
final class PodcastRoutingTests: XCTestCase {
    func testRoutedShowsUseTheRelayOrFail() async throws {
        let suite = "podcast-routes-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let relayed = URL(string: "https://dvr.local/api/v1/relay?exit=us&url=feed")!
        let fetched = FetchLog()
        let library = PodcastLibrary(defaults: defaults, directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite)) { url in
            await fetched.add(url)
            return Data(feedXML.utf8)
        }
        let show = try await library.follow(address: feedURL.absoluteString)
        let episode = library.episodes(of: show)[0]
        XCTAssertEqual(try library.playbackURL(episode), episode.audioURL, "direct by default")

        library.setRoute("us", for: show)
        XCTAssertThrowsError(try library.playbackURL(episode), "no relay (server not connected): don't play without the VPN") {
            XCTAssertEqual($0 as? PodcastError, .exitUnavailable)
        }
        library.relay = { url, exit in exit == "us" ? relayed : nil }
        XCTAssertEqual(try library.playbackURL(episode), relayed)
        await library.refresh()
        let last = await fetched.urls.last
        XCTAssertEqual(last, relayed, "the feed refreshes through the exit too")

        let relaunched = PodcastLibrary(defaults: defaults, directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
        XCTAssertEqual(relaunched.route(for: show), "us", "routes are saved")
        library.setRoute(nil, for: show)
        XCTAssertEqual(try library.playbackURL(episode), episode.audioURL)
        defaults.removePersistentDomain(forName: suite)
    }
}

private actor FetchLog {
    var urls: [URL] = []
    func add(_ url: URL) { urls.append(url) }
}
