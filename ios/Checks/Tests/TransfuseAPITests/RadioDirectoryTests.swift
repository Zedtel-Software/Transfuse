import XCTest
@testable import TransfuseAPI

final class RadioDirectoryTests: XCTestCase {
    func testDirectory() {
        let json = #"{"sites":{"a":{"name":"A","stream":"https://rx.test/"}},"web":[{"name":"W","url":"https://w.test/s"}],"sxm":[{"name":"S","channel":"s"}],"terrestrial":[{"site":"a","name":"T","mhz":88.9,"mod":"wfm"}]}"#
        let found = RadioStreams.parseDirectory(Data(json.utf8))
        XCTAssertEqual(found.map(\.name), ["W", "T"])
        XCTAssertEqual(found.map(\.kind), ["web", "terrestrial"])
        XCTAssertEqual(found.last?.url.absoluteString, "https://rx.test/tune?mhz=88.9&mod=wfm")
    }
}
