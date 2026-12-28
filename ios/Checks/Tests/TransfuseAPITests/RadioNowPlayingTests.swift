import XCTest
@testable import TransfuseAPI

final class RadioNowPlayingTests: XCTestCase {
    func testTitleAndQuery() {
        XCTAssertEqual(ICY.title(in: "StreamTitle='Rush - Tom Sawyer';StreamUrl='';\0\0"), "Rush - Tom Sawyer")
        XCTAssertNil(ICY.title(in: "StreamTitle='';"))
        XCTAssertEqual(RadioLyrics.query(for: "Rush - Tom Sawyer")?.title, "Tom Sawyer")
        XCTAssertNil(RadioLyrics.query(for: "Station ID"))
    }

    func testPeakingFilterBoostsItsFrequency() {
        let filter = Biquad.peaking(frequency: 1000, gain: 12, sampleRate: 48000)
        var state = (0.0, 0.0), peak = 0.0
        for n in 0..<48000 {
            let y = filter.process(0.1 * sin(2 * Double.pi * 1000 * Double(n) / 48000), &state)
            if n > 4800 { peak = max(peak, abs(y)) }
        }
        XCTAssertEqual(peak, 0.1 * pow(10, 12.0 / 20), accuracy: 0.005)
    }
}
