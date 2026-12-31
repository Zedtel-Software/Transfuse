import Foundation
import XCTest
@testable import TransfuseAPI

final class EpisodeToPlayTests: XCTestCase {
    private func episode(_ id: String, season: Int, played: Bool = false, ticks: Int = 0) throws -> JellyfinItem {
        let json = """
        {"Id":"\(id)","Name":"\(id)","Type":"Episode","ParentIndexNumber":\(season),
         "UserData":{"Played":\(played),"PlaybackPositionTicks":\(ticks)}}
        """
        return try JSONDecoder.jellyfin.decode(JellyfinItem.self, from: Data(json.utf8))
    }

    func testSpecialsDontComeFirst() throws {
        let special = try episode("special", season: 0)
        let first = try episode("one", season: 1, played: true), second = try episode("two", season: 1)
        XCTAssertEqual(JellyfinConnection.episodeToPlay([special, first, second])?.id, "two")
        XCTAssertEqual(JellyfinConnection.episodeToPlay([special, first])?.id, "one")
        XCTAssertEqual(JellyfinConnection.episodeToPlay([special])?.id, "special")
        let halfway = try episode("halfway", season: 0, ticks: 600_000_000)
        XCTAssertEqual(JellyfinConnection.episodeToPlay([halfway, second])?.id, "halfway")
    }
}
