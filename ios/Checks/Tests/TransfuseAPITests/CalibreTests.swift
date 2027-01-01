import Foundation
import XCTest
@testable import TransfuseAPI

final class HTTPAuthTests: XCTestCase {
    func testMD5VectorsFromRFC1321() {
        XCTAssertEqual(MD5.hex(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(MD5.hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(MD5.hex("message digest"), "f96b697d7cb7938d525a2f31aaf161d0")
        XCTAssertEqual(MD5.hex(String(repeating: "1234567890", count: 8)), "57edf4a22be3c955ac49da2e2107b67a")
    }

    /// The worked example in RFC 2617 §3.5.
    func testDigestResponseFromRFC2617() {
        let header = #"Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41""#
        let challenge = HTTPAuthChallenge.parse(header)
        XCTAssertEqual(challenge, .digest(realm: "testrealm@host.com", nonce: "dcd98b7102dd2f0e8b11d0f600bfb0c093", qop: "auth",
                                          opaque: "5ccc069c403ebaf9f0171e9517f40e41", algorithm: nil))
        var auth = HTTPAuthenticator(username: "Mufasa", password: "Circle Of Life", challenge: challenge!)
        let value = auth.header(method: "GET", uri: "/dir/index.html", cnonce: "0a4f113b")
        XCTAssertTrue(value.contains(#"response="6629fae49393a05397450978507c4ef1""#), value)
        XCTAssertTrue(value.contains("nc=00000001"))
        XCTAssertTrue(auth.header(method: "GET", uri: "/dir/index.html", cnonce: "0a4f113b").contains("nc=00000002"), "the nonce count goes up")
        XCTAssertEqual(HTTPAuthChallenge.parse(#"Basic realm="calibre""#), .basic)
        var basic = HTTPAuthenticator(username: "alex", password: "pw", challenge: .basic)
        XCTAssertEqual(basic.header(method: "GET", uri: "/"), "Basic YWxleDpwdw==")
        XCTAssertEqual(HTTPAuthenticator.requestURI(URL(string: "http://h:8080/opds/search/a%20b?library_id=x")!), "/opds/search/a%20b?library_id=x")
    }
}

final class OPDSTests: XCTestCase {
    func testParsesNavigationAndAcquisitionFeeds() throws {
        let base = URL(string: "http://books.local:8080/opds")!
        let nav = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>calibre Library</title>
        <link rel="search" href="/opds/search/{searchTerms}?library_id=library" type="application/atom+xml"/>
        <entry><title>By Newest</title><id>n1</id><content type="text">Books sorted by Date</content>
        <link href="/opds/navcatalog/4f6e?library_id=library" type="application/atom+xml;type=feed;profile=opds-catalog;kind=navigation"/></entry>
        </feed>
        """
        let feed = try OPDSParser.feed(Data(nav.utf8), base: base)
        XCTAssertEqual(feed.title, "calibre Library")
        XCTAssertFalse(feed.isAcquisition)
        XCTAssertEqual(feed.entries.first?.navigation?.absoluteString, "http://books.local:8080/opds/navcatalog/4f6e?library_id=library")
        XCTAssertEqual(feed.entries.first?.summary, "Books sorted by Date")
        XCTAssertEqual(feed.searchURL("slow tides")?.absoluteString, "http://books.local:8080/opds/search/slow%20tides?library_id=library")

        let books = """
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:dc="http://purl.org/dc/terms/"><title>By Newest</title>
        <link rel="next" href="/opds/navcatalog/4f6e?library_id=library&amp;offset=25" type="application/atom+xml"/>
        <entry><title>The Slow Tides</title><author><name>Marah Vane</name></author><id>urn:uuid:1</id>
        <published>2026-10-11T01:26:49+00:00</published>
        <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">TAGS: Coastal, Fiction<br/>SERIES: Harbour [1]<br/><p>A town &amp; its tide.</p></div></content>
        <link type="application/x-mobipocket-ebook" href="/get/mobi/1/library" rel="http://opds-spec.org/acquisition" length="9000"/>
        <link type="application/epub+zip" href="/get/epub/1/library" rel="http://opds-spec.org/acquisition" length="2401"/>
        <link type="image/jpeg" href="/get/cover/1/library" rel="http://opds-spec.org/cover"/>
        <link type="image/jpeg" href="/get/thumb/1/library" rel="http://opds-spec.org/thumbnail"/>
        </entry></feed>
        """
        let page = try OPDSParser.feed(Data(books.utf8), base: URL(string: "http://books.local:8080/opds/navcatalog/4f6e?library_id=library")!)
        XCTAssertTrue(page.isAcquisition)
        XCTAssertEqual(page.next?.absoluteString, "http://books.local:8080/opds/navcatalog/4f6e?library_id=library&offset=25")
        let book = try XCTUnwrap(page.entries.first)
        XCTAssertEqual(book.author, "Marah Vane")
        XCTAssertEqual(book.acquisitions.map(\.format), ["MOBI", "EPUB"])
        XCTAssertEqual(book.readable?.format, "EPUB", "EPUB is preferred")
        XCTAssertEqual(book.readable?.length, 2401)
        XCTAssertEqual(book.thumbnail?.path, "/get/thumb/1/library")
        XCTAssertEqual(book.cover?.path, "/get/cover/1/library")
        XCTAssertEqual(book.summary, "TAGS: Coastal, Fiction\nSERIES: Harbour [1]\n\nA town & its tide.", "the description stays its own paragraph")
        XCTAssertNotNil(book.published)

        XCTAssertThrowsError(try OPDSParser.feed(Data("<html><body/></html>".utf8), base: base))
        XCTAssertEqual(CalibreConnection.catalogURL("books.local")?.absoluteString, "http://books.local:8080/opds")
        XCTAssertEqual(CalibreConnection.catalogURL("https://books.example.com")?.absoluteString, "https://books.example.com/opds")
        XCTAssertEqual(CalibreConnection.catalogURL("http://nas:8083/opds/")?.absoluteString, "http://nas:8083/opds/", "another server's catalog URL is kept")
    }

    func testOpenSearchDescription() {
        let doc = #"<OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/"><Url type="text/html" template="/search?q={searchTerms}"/><Url type="application/atom+xml" template="/opds/search?q={searchTerms}"/></OpenSearchDescription>"#
        XCTAssertEqual(OPDSParser.openSearchTemplate(Data(doc.utf8), base: URL(string: "http://nas:8083/opds/osd")!), "http://nas:8083/opds/search?q={searchTerms}")
    }
}

/// Against a running calibre-server: CALIBRE_TEST_SERVER=http://127.0.0.1:8085
/// CALIBRE_TEST_USER=alex CALIBRE_TEST_PASSWORD=… (Basic or Digest auth mode; CALIBRE_TEST_AUTH=digest
/// also checks a wrong password).
@MainActor
final class CalibreIntegrationTests: XCTestCase {
    func testConnectBrowseSearchAndDownload() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["CALIBRE_TEST_SERVER"] else { throw XCTSkip("Set CALIBRE_TEST_SERVER") }
        let suite = "calibre-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let calibre = CalibreConnection(defaults: defaults)
        // A rejected Basic credential stalls Linux URLSession, so the wrong-password check runs
        // against a Digest-mode server (CALIBRE_TEST_AUTH=digest), which this client answers itself.
        if env["CALIBRE_TEST_AUTH"] == "digest" {
            do {
                try await calibre.connect(to: server, username: env["CALIBRE_TEST_USER"] ?? "alex", password: "wrong")
                XCTFail("wrong password accepted")
            } catch let error as ServerError {
                XCTAssertEqual(error.status, 401)
            }
        }
        try await calibre.connect(to: server, username: env["CALIBRE_TEST_USER"] ?? "alex", password: env["CALIBRE_TEST_PASSWORD"] ?? "")
        XCTAssertEqual(calibre.state, .connected)
        let root = try XCTUnwrap(calibre.root)
        XCTAssertTrue(root.entries.contains { $0.title == "By Newest" })
        XCTAssertEqual(Set(calibre.newest.map(\.title)), ["The Slow Tides", "Northern Static", "Paper Cities"])

        let results = try await calibre.search("tides")
        XCTAssertEqual(results.entries.map(\.title), ["The Slow Tides"])
        let book = try XCTUnwrap(results.entries.first)
        XCTAssertEqual(book.author, "Marah Vane")
        XCTAssertTrue(book.summary.contains("Harbour"))
        let epub = try XCTUnwrap(book.readable)
        XCTAssertEqual(epub.format, "EPUB")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).epub")
        try await calibre.download(epub.url, to: file)
        let data = try Data(contentsOf: file)
        XCTAssertEqual(Array(data.prefix(2)), Array("PK".utf8), "an EPUB is a ZIP")
        // Calibre writes the current metadata into the file on download, so it differs a little from the listed length.
        XCTAssertEqual(Double(data.count), Double(epub.length ?? 0), accuracy: 512)
        let cover = await calibre.image(try XCTUnwrap(book.thumbnail))
        XCTAssertEqual(cover.map { Array($0.prefix(2)) }, [0xFF, 0xD8], "a JPEG thumbnail, fetched with the sign-in")

        // Paging through a navigation entry.
        let titles = try XCTUnwrap(root.entries.first { $0.title == "By Title" }?.navigation)
        let page = try await calibre.feed(titles)
        XCTAssertEqual(page.entries.map(\.title), ["Northern Static", "Paper Cities", "The Slow Tides"])

        let relaunched = CalibreConnection(defaults: defaults)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.state, .connected, "address, user and password are remembered")
        relaunched.disconnect()
        XCTAssertNil(defaults.string(forKey: "CalibreURL"))
        try? FileManager.default.removeItem(at: file)
        defaults.removePersistentDomain(forName: suite)
    }
}

final class CalibreHostTests: XCTestCase {
    func testSignInStaysAtTheLibrary() {
        func own(_ url: String, _ library: String) -> Bool { OPDSClient.isOwn(URL(string: url)!, of: URL(string: library)!) }
        XCTAssertTrue(own("http://books.local:8080/get/1", "http://books.local:8080/opds"))
        XCTAssertTrue(own("https://Books.example/cover", "http://books.example/opds"))
        XCTAssertFalse(own("http://elsewhere.example/cover", "http://books.local:8080/opds"))
        XCTAssertFalse(own("http://books.local:9000/cover", "http://books.local:8080/opds"))
        XCTAssertFalse(own("http://books.example/cover", "https://books.example/opds"))
    }
}

final class CalibreFallbackTests: XCTestCase {
    @MainActor func testAnUnreachableFallbackIsKept() async {
        let defaults = UserDefaults(suiteName: "calibre-fallback-tests")!
        defaults.removePersistentDomain(forName: "calibre-fallback-tests")
        let calibre = CalibreConnection(defaults: defaults)
        let saved = SharedSources.Calibre(url: "http://127.0.0.1:1/opds", user: "alex", password: "pw")
        await calibre.adopt(saved)
        XCTAssertFalse(calibre.isConnected)
        XCTAssertEqual(calibre.shared, saved)
        // So when Diffuse comes back it's still counted as yours.
        let own = SourceRules.own(current: SharedSources(calibre: calibre.shared), last: SharedSources(),
                                  kept: SharedSources(calibre: saved))
        XCTAssertEqual(own.calibre, saved)
        calibre.disconnect()
    }
}
