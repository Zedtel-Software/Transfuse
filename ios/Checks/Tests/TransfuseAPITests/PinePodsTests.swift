import Foundation
import XCTest
@testable import TransfuseAPI

final class PinePodsTests: XCTestCase {
    func testMixedKeyCasing() throws {
        let json = #"{"episodes":[{"Episodeid":7,"Episodeurl":"https://x.test/a.mp3","Listenduration":42,"Completed":false,"is_youtube":false,"Episodeduration":100}]}"#
        struct Reply: Decodable { var episodes: [PinePodsAPI.Episode] }
        let e = try PinePodsAPI.decode(Reply.self, from: Data(json.utf8)).episodes[0]
        XCTAssertEqual(e.episodeid, 7)
        XCTAssertEqual(e.listenduration, 42)
        XCTAssertEqual(e.isYoutube, false)
    }
}
