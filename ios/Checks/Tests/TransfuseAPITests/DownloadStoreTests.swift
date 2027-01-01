import XCTest
@testable import TransfuseAPI

final class DownloadStoreTests: XCTestCase {
    private func record() -> DownloadRecord {
        DownloadRecord(itemID: "a", profile: "me", server: "http://media.local:8096", user: "alex",
                       title: "Neon Harvest", subtitle: "2025", runtime: 100)
    }

    func testSavesAndLoads() {
        let store = DownloadStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(store.load(), [])
        store.save([record()])
        XCTAssertEqual(store.load().map(\.id), ["a|me"])
    }

    func testResumeStartsOverNearTheEnd() {
        var r = record()
        r.watched(to: 40)
        XCTAssertEqual(r.resumePosition, 40)
        r.watched(to: 97)
        XCTAssertEqual(r.resumePosition, 0)
    }

    func testNewerPlaceWins() {
        var r = record()
        let then = Date(timeIntervalSince1970: 1_000), now = Date(timeIntervalSince1970: 2_000)
        r.watched(to: 40, at: now)
        XCTAssertTrue(r.reconcile(serverPosition: 10, serverPlayed: false, serverDate: then))
        XCTAssertEqual(r.position, 40)
        r.watched(to: 40, at: then)
        XCTAssertFalse(r.reconcile(serverPosition: 70, serverPlayed: false, serverDate: now))
        XCTAssertEqual(r.position, 70)
        XCTAssertFalse(r.unsynced)
    }

    func testOnlyAnUnreachableServerStopsTheSync() {
        XCTAssertTrue(DownloadRecord.serverAnswered(ServerError(status: 404, message: "Not found")))
        XCTAssertFalse(DownloadRecord.serverAnswered(ServerError(status: 0, message: "Offline")))
        XCTAssertFalse(DownloadRecord.serverAnswered(URLError(.notConnectedToInternet)))
    }

    func testReadsJellyfinDates() {
        XCTAssertEqual(DownloadRecord.date("1970-01-01T00:16:40.1234567Z"), Date(timeIntervalSince1970: 1_000))
        XCTAssertNil(DownloadRecord.date(nil))
    }
}
