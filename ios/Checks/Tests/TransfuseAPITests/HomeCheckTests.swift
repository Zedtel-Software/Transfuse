import Foundation
import XCTest
@testable import TransfuseAPI

final class HomeCheckTests: XCTestCase {
    private let home = URL(string: "http://192.168.1.20:8000")!
    private let request = URL(string: "http://192.168.1.20:8000/api/v1/recordings")!

    private func allows(_ check: HomeCheck, _ url: URL, answer: String?, at now: Date = Date()) async -> Bool {
        (try? await check.allow(url, now: now, ask: { _ in answer })) != nil
    }

    func testASignInGoesOnlyWhereTheServerAnswers() async {
        let check = HomeCheck()
        check.protect(home, id: "mine")
        let stranger = await allows(check, request, answer: "another")
        XCTAssertFalse(stranger)
        let nothing = await allows(check, request, answer: nil)
        XCTAssertFalse(nothing)
        let mine = await allows(check, request, answer: "mine")
        XCTAssertTrue(mine)
    }

    func testAnAnswerCountsBrieflyAndNotAcrossNetworks() async {
        let check = HomeCheck()
        check.protect(home, id: "mine")
        let start = Date()
        _ = await allows(check, request, answer: "mine", at: start)
        let soon = await allows(check, request, answer: nil, at: start + 1)
        XCTAssertTrue(soon)
        let later = await allows(check, request, answer: nil, at: start + HomeCheck.trust + 1)
        XCTAssertFalse(later)
        _ = await allows(check, request, answer: "mine", at: start)
        check.forget()
        let elsewhere = await allows(check, request, answer: nil, at: start + 1)
        XCTAssertFalse(elsewhere)
    }

    func testOtherAddressesAndHTTPSAreLeftAlone() async {
        let check = HomeCheck()
        check.protect(home, id: "mine")
        for address in ["https://192.168.1.20:8000/x", "http://192.168.1.30:8096/x", "http://192.168.1.20:8096/x"] {
            let through = await allows(check, URL(string: address)!, answer: nil)
            XCTAssertTrue(through, address)
        }
    }
}
