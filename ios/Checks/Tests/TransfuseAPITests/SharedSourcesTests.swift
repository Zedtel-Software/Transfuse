import XCTest
@testable import TransfuseAPI

final class SharedSourcesTests: XCTestCase {
    func testMineFirstFallsBackToDiffuse() {
        XCTAssertEqual(SourcePreference.mine.pick(own: "a", theirs: "b", ownUp: true, diffuseUp: true), "a")
        XCTAssertEqual(SourcePreference.mine.pick(own: "a", theirs: "b", ownUp: false, diffuseUp: false), "b")
        XCTAssertEqual(SourcePreference.mine.pick(own: nil, theirs: "b", ownUp: true, diffuseUp: true), "b")
    }

    func testDiffuseFirstFallsBackToMineWhenDiffuseIsDown() {
        XCTAssertEqual(SourcePreference.diffuse.pick(own: "a", theirs: "b", ownUp: true, diffuseUp: true), "b")
        XCTAssertEqual(SourcePreference.diffuse.pick(own: "a", theirs: "b", ownUp: true, diffuseUp: false), "a")
        XCTAssertEqual(SourcePreference.diffuse.pick(own: nil, theirs: "b", ownUp: true, diffuseUp: false), "b")
    }

    func testOffIgnoresDiffuse() {
        XCTAssertNil(SourcePreference.off.pick(own: nil, theirs: "b", ownUp: true, diffuseUp: true))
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
