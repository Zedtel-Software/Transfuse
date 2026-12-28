import XCTest
@testable import TransfuseAPI

final class SharedSourcesTests: XCTestCase {
    func testDiffuseMode() {
        XCTAssertEqual(DiffuseMode.initial(saved: nil, hasOwnSources: false), .provider)
        XCTAssertEqual(DiffuseMode.initial(saved: nil, hasOwnSources: true), .dvr)
        XCTAssertEqual(DiffuseMode.initial(saved: "provider", hasOwnSources: true), .provider)
        XCTAssertEqual(DiffuseMode.initial(saved: "off", hasOwnSources: false), .off)
    }

    func testProfiles() {
        func named(_ name: String) -> Profile { Profile(name: name, role: "Standard", hue: 0, isKid: false, hasPIN: false) }
        let sam = named("Sam"), alex = named("Alex"), starter = named("Me")
        XCTAssertEqual(ProfileSync.merge(local: [starter], remote: [sam], last: nil), [sam])
        XCTAssertEqual(ProfileSync.merge(local: [alex], remote: [sam], last: nil), [sam, alex])
        XCTAssertEqual(ProfileSync.merge(local: [sam], remote: [sam, alex], last: [sam]), [sam, alex])
        XCTAssertEqual(ProfileSync.merge(local: [sam], remote: [sam, alex], last: [sam, alex]), [sam])
    }
}
