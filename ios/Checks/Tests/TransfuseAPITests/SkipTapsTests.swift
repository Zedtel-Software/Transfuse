import XCTest
@testable import TransfuseAPI

final class SkipTapsTests: XCTestCase {
    func testADoubleTapSkipsAndEveryQuickTapAfterItSkipsAgain() {
        var taps = SkipTaps()
        XCTAssertFalse(taps.tap(.ahead, at: 10))
        XCTAssertTrue(taps.tap(.ahead, at: 10.2))
        XCTAssertTrue(taps.tap(.ahead, at: 10.8))
        XCTAssertTrue(taps.tap(.ahead, at: 11.5))
    }

    func testSlowTapsAreSingle() {
        var taps = SkipTaps()
        XCTAssertFalse(taps.tap(.ahead, at: 10))
        XCTAssertFalse(taps.tap(.ahead, at: 10.5))
        XCTAssertTrue(taps.tap(.ahead, at: 10.7))
        XCTAssertFalse(taps.tap(.ahead, at: 12))
    }

    func testTheOtherSideStartsOver() {
        var taps = SkipTaps()
        XCTAssertFalse(taps.tap(.ahead, at: 10))
        XCTAssertTrue(taps.tap(.ahead, at: 10.2))
        XCTAssertFalse(taps.tap(.back, at: 10.4))
        XCTAssertTrue(taps.tap(.back, at: 10.6))
    }
}
