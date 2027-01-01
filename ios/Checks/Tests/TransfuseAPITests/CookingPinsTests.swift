import XCTest
@testable import TransfuseAPI

final class CookingPinsTests: XCTestCase {
    func testPinsStayInOrderWithoutRepeats() {
        var pins = CookingPins()
        pins.add(90.7)
        pins.add(12)
        pins.add(90.2)
        XCTAssertEqual(pins.times, [12, 90])
    }

    func testTenIsTheMost() {
        var pins = CookingPins()
        for minute in 1...12 { pins.add(Double(minute * 60)) }
        XCTAssertEqual(pins.times.count, 10)
        XCTAssertEqual(pins.times.last, 600)
        XCTAssertTrue(pins.isFull)
    }
}
