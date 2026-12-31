import Foundation
import XCTest
@testable import TransfuseAPI

final class PinePodsTests: XCTestCase {
    func testNewerPositionWins() {
        // Never agreed: the further one.
        XCTAssertEqual(PinePodsAPI.merge(local: 600, remote: 100, base: nil), 600)
        // Only the iPad moved, even backwards.
        XCTAssertEqual(PinePodsAPI.merge(local: 50, remote: 300, base: 300), 50)
        // Only the server moved.
        XCTAssertEqual(PinePodsAPI.merge(local: 300, remote: 900, base: 300), 900)
        // Both moved.
        XCTAssertEqual(PinePodsAPI.merge(local: 500, remote: 400, base: 300), 500)
    }

    func testDates() {
        XCTAssertEqual(PinePodsAPI.date("2026-12-23T21:00:00"), PinePodsAPI.date("2026-12-23 21:00:00+00:00"))
        XCTAssertNotNil(PinePodsAPI.date("2026-12-23T21:00:00"))
    }

    func testMixedKeyCasing() throws {
        let json = #"{"episodes":[{"Episodeid":7,"Episodeurl":"https://x.test/a.mp3","Listenduration":42,"Completed":false,"is_youtube":false,"Episodeduration":100}]}"#
        struct Reply: Decodable { var episodes: [PinePodsAPI.Episode] }
        let e = try PinePodsAPI.decode(Reply.self, from: Data(json.utf8)).episodes[0]
        XCTAssertEqual(e.episodeid, 7)
        XCTAssertEqual(e.listenduration, 42)
        XCTAssertEqual(e.isYoutube, false)
    }
}

extension PinePodsTests {
    func testWhoeverChangedPlayedWins() {
        // Marked unplayed here.
        XCTAssertFalse(PinePodsAPI.played(local: false, remote: true, agreed: true))
        // Started again elsewhere: this device's "played" doesn't override it.
        XCTAssertFalse(PinePodsAPI.played(local: true, remote: false, agreed: true))
        // Finished on either side.
        XCTAssertTrue(PinePodsAPI.played(local: true, remote: false, agreed: false))
        XCTAssertTrue(PinePodsAPI.played(local: false, remote: true, agreed: false))
        XCTAssertTrue(PinePodsAPI.played(local: false, remote: true, agreed: nil))
    }
}
