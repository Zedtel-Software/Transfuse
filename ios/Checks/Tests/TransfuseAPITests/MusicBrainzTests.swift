import Foundation
import XCTest
@testable import TransfuseAPI

final class MusicBrainzTests: XCTestCase {
    func testMembers() throws {
        let json = """
        {"relations":[{"type":"member of band","artist":{"id":"1","name":"Band"}},
                      {"type":"member of band","artist":{"id":"1","name":"Band"}},
                      {"type":"married","artist":{"id":"2","name":"Other"}},{"type":"wikidata"}]}
        """
        let members = try MusicBrainz.members(of: "Drummer", isPerson: true, from: Data(json.utf8))
        XCTAssertEqual(members, [MusicBrainz.Member(person: "Drummer", band: "Band")])
    }
}
