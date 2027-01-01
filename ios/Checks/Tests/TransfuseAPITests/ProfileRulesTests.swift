import XCTest
@testable import TransfuseAPI

final class ProfileRulesTests: XCTestCase {
    private func profile(_ name: String, kid: Bool = false, pin: Bool = false) -> Profile {
        Profile(name: name, role: "", hue: 0, isKid: kid, hasPIN: pin)
    }

    func testKidCannotBecomeAnAdultWithoutAPIN() {
        let kid = profile("Sam", kid: true), locked = profile("Ana", pin: true), open = profile("Bo")
        XCTAssertEqual(ProfileRules.lock(switchingTo: open, from: kid, among: [locked, open, kid]), .enter([locked], adult: true))
        XCTAssertEqual(ProfileRules.lock(switchingTo: locked, from: kid, among: [locked, kid]), .enter([locked], adult: false))
        XCTAssertNil(ProfileRules.lock(switchingTo: open, from: kid, among: [locked, open, kid], adultVerified: true))
        // No adult has one yet: it's chosen first.
        XCTAssertEqual(ProfileRules.lock(switchingTo: open, from: kid, among: [open, kid]), .create(open))
    }

    func testAPINIsChosenBeforeKidsMode() {
        let kid = profile("Sam", kid: true), me = profile("Bo"), other = profile("Ana")
        XCTAssertEqual(ProfileRules.lock(switchingTo: kid, from: me, among: [other, me, kid]), .create(me))
        XCTAssertNil(ProfileRules.lock(switchingTo: kid, from: me, among: [me, profile("Ana", pin: true), kid]))
    }

    func testBetweenAdultsAndBetweenKidsNothingIsAsked() {
        let a = profile("Ana"), b = profile("Bo"), k = profile("Sam", kid: true), l = profile("Lu", kid: true)
        XCTAssertNil(ProfileRules.lock(switchingTo: b, from: a, among: [a, b]))
        XCTAssertNil(ProfileRules.lock(switchingTo: l, from: k, among: [a, k, l]))
        XCTAssertNil(ProfileRules.adultLock(active: k, among: [k, l]))
    }

    func testNotificationsStopAtKidsModeAndUnenteredPINs() {
        XCTAssertFalse(ProfileRules.opensNotification(active: profile("Sam", kid: true), pickerShowing: false))
        XCTAssertFalse(ProfileRules.opensNotification(active: profile("Ana", pin: true), pickerShowing: true))
        XCTAssertTrue(ProfileRules.opensNotification(active: profile("Ana", pin: true), pickerShowing: false))
        XCTAssertTrue(ProfileRules.opensNotification(active: profile("Bo"), pickerShowing: true))
    }

    func testKidsSeeOnlyTheirOwnDownloads() {
        func download(_ item: String, _ owner: String) -> DownloadRecord {
            DownloadRecord(itemID: item, profile: owner, server: "", user: "", title: item, subtitle: "", runtime: 1)
        }
        let all = [download("film", "ana"), download("cartoon", "sam")]
        XCTAssertEqual(all.visible(to: "sam", isKid: true).map(\.itemID), ["cartoon"])
        XCTAssertEqual(all.visible(to: "ana", isKid: false).count, 2)
        XCTAssertNil(all.record(for: "film", profile: "sam", isKid: true))
        XCTAssertEqual(all.record(for: "cartoon", profile: "ana", isKid: false)?.profile, "sam")
    }
}
