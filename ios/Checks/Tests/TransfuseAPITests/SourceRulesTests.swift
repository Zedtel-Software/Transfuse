import XCTest
@testable import TransfuseAPI

final class SourceRulesTests: XCTestCase {
    private func jellyfin(_ url: String) -> SharedSources.Jellyfin { .init(url: url, user: "u", userID: "1", token: "t") }
    private func sources(_ url: String?) -> SharedSources { SharedSources(jellyfin: url.map(jellyfin)) }

    func testWaitsForAPasswordOrAnAddress() {
        XCTAssertFalse(SourceRules.isReady(needsPassword: true, hasAddress: true, chosenMode: nil))
        XCTAssertFalse(SourceRules.isReady(needsPassword: false, hasAddress: false, chosenMode: nil))
        XCTAssertTrue(SourceRules.isReady(needsPassword: false, hasAddress: false, chosenMode: "off"))
    }

    func testOnlyEverythingModeSwitchesWhileRunning() {
        XCTAssertTrue(SourceRules.needsDecision(resolved: false, mode: .dvr, connected: false, fromDiffuse: false))
        XCTAssertTrue(SourceRules.needsDecision(resolved: true, mode: .provider, connected: false, fromDiffuse: true))
        XCTAssertTrue(SourceRules.needsDecision(resolved: true, mode: .provider, connected: true, fromDiffuse: false))
        XCTAssertFalse(SourceRules.needsDecision(resolved: true, mode: .provider, connected: true, fromDiffuse: true))
        XCTAssertFalse(SourceRules.needsDecision(resolved: true, mode: .dvr, connected: true, fromDiffuse: false))
        XCTAssertTrue(SourceRules.staysOnOwn(resolved: true, answered: false, fromDiffuse: false))
        XCTAssertFalse(SourceRules.staysOnOwn(resolved: true, answered: false, fromDiffuse: true))
    }

    func testYourOwnSourcesAreRemembered() {
        // Connected and not Diffuse's: yours now. Diffuse's: what was saved stays.
        XCTAssertEqual(SourceRules.own(current: sources("http://mine"), last: sources("http://theirs"), kept: sources(nil)), sources("http://mine"))
        XCTAssertEqual(SourceRules.own(current: sources("http://theirs"), last: sources("http://theirs"), kept: sources("http://mine")), sources("http://mine"))
    }

    func testDiffuseGoingDown() {
        let theirs = sources("http://theirs")
        XCTAssertTrue(SourceRules.dropWithoutDiffuse(current: theirs, last: theirs, own: sources(nil)).jellyfin)
        // A fallback replaces it without a disconnect; one you connected yourself stays.
        XCTAssertFalse(SourceRules.dropWithoutDiffuse(current: theirs, last: theirs, own: sources("http://mine")).jellyfin)
        XCTAssertFalse(SourceRules.dropWithoutDiffuse(current: sources("http://else"), last: theirs, own: sources(nil)).jellyfin)
    }

    func testOnlyOneSideIsConnected() {
        XCTAssertEqual(SourceRules.dropNotIn(sources(nil), current: sources("http://mine")), .init(jellyfin: true))
        XCTAssertEqual(SourceRules.dropNotIn(sources("http://theirs"), current: sources("http://mine")), .init())
    }
}
