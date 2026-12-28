import XCTest
@testable import TransfuseAPI

final class LRCTests: XCTestCase {
    func testParse() {
        let lines = RadioLyrics.parse("[00:01.50] one\n[ar:someone]\n[01:02.00]two")
        XCTAssertEqual(lines.map(\.text), ["one", "two"])
        XCTAssertEqual(lines.map(\.time), [1.5, 62])
    }
}
