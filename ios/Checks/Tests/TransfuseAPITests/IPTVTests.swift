import Foundation
import XCTest
@testable import TransfuseAPI

final class IPTVTests: XCTestCase {
    func testPlaylist() {
        let text = """
        #EXTM3U url-tvg="guide.xml"
        #EXTINF:-1 tvg-id="a.tv" tvg-chno="2" tvg-logo="/a.png" group-title="News, World",Channel A, live
        http://host/a.m3u8
        #EXTINF:-1,Channel B
        streams/b.m3u8
        """
        let result = M3U.parse(text, base: URL(string: "https://example.test/iptv/channels.m3u")!)
        XCTAssertEqual(result.guide?.absoluteString, "https://example.test/iptv/guide.xml")
        XCTAssertEqual(result.channels.map(\.name), ["Channel A, live", "Channel B"])
        XCTAssertEqual(result.channels[0].group, "News, World")
        XCTAssertEqual(result.channels[0].number, "2")
        XCTAssertEqual(result.channels[0].guideID, "a.tv")
        XCTAssertEqual(result.channels[1].stream.absoluteString, "https://example.test/iptv/streams/b.m3u8")
    }

    func testGuide() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tv><channel id="a.tv"><display-name>A</display-name></channel>
        <programme start="20261227080000 -0500" stop="20261227090000 -0500" channel="a.tv">
          <title>Morning &amp; News</title><sub-title>One</sub-title><desc>Words</desc><category>News</category>
        </programme>
        <programme start="20261201000000 +0000" stop="20261201010000 +0000" channel="a.tv"><title>Old</title></programme></tv>
        """
        let start = try XCTUnwrap(XMLTVParser.date("20261227120000 +0000"))
        let list = try XMLTVParser.parse(Data(xml.utf8), window: DateInterval(start: start, duration: 6 * 3600))
        XCTAssertEqual(list.map(\.title), ["Morning & News"])
        XCTAssertEqual(list[0].start, XMLTVParser.date("20261227130000"))
        XCTAssertEqual(list[0].subtitle, "One")
        XCTAssertEqual(list[0].category, "News")
    }
}
