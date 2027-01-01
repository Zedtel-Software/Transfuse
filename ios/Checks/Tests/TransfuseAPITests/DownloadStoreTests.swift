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

    func testKeepsThumbnailsByName() {
        let server = Trickplay(width: 320, height: 180, columns: 10, rows: 10, count: 150, interval: 10,
                               sheets: [URL(string: "http://media.local:8096/0.jpg")!, URL(string: "http://media.local:8096/1.jpg")!])
        var r = record()
        r.stills = Stills(server, files: ["x.jpg", "y.jpg"])
        let store = DownloadStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        store.save([r])
        let folder = URL(fileURLWithPath: "/tmp/moved")
        let saved = store.load().first?.stills?.trickplay { folder.appendingPathComponent($0) }
        XCTAssertEqual(saved?.sheets.map(\.path), ["/tmp/moved/x.jpg", "/tmp/moved/y.jpg"])
        XCTAssertEqual(saved?.tile(at: 1250), .init(sheet: folder.appendingPathComponent("y.jpg"), column: 5, row: 2))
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

    private func queued(_ item: String, converts: Bool? = nil, state: DownloadRecord.State = .queued) -> DownloadRecord {
        var record = record()
        record.itemID = item
        record.state = state
        record.converts = converts
        record.added = Date(timeIntervalSince1970: Double(item.utf8.first ?? 0))
        return record
    }

    private let server = "http://media.local:8096"

    func testFourAtOnce() {
        let all = ["a", "b", "c", "d", "e"].map { queued($0) }
        XCTAssertEqual(all.next(from: server, starting: []), ["a|me", "b|me", "c|me", "d|me"])
        XCTAssertEqual(all.next(from: server, starting: ["a|me", "b|me", "c|me"]), ["d|me"])
        XCTAssertEqual(all.next(from: "http://other", starting: []), [])
    }

    func testOnlyTwoConversions() {
        let all = [queued("a", converts: true, state: .downloading), queued("b", converts: true),
                   queued("c", converts: true), queued("d", converts: false)]
        XCTAssertEqual(all.next(from: server, starting: []), ["b|me", "d|me"])
        XCTAssertTrue(all.canConvert("b|me", starting: ["b|me"]))
        XCTAssertFalse(all.canConvert("c|me", starting: ["b|me", "c|me"]))
    }

    func testInterruptedDownloads() {
        let all = [queued("a", state: .downloading), queued("b", state: .downloading), queued("c")]
        XCTAssertEqual(all.interrupted(running: ["a|me"], starting: []), ["b|me"])
    }

    func testReadsAListSavedBefore() throws {
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record())) as? [String: Any])
        saved["converts"] = nil
        let old = try JSONDecoder().decode(DownloadRecord.self, from: JSONSerialization.data(withJSONObject: saved))
        XCTAssertNil(old.converts)
    }

    func testReadsJellyfinDates() {
        XCTAssertEqual(DownloadRecord.date("1970-01-01T00:16:40.1234567Z"), Date(timeIntervalSince1970: 1_000))
        XCTAssertNil(DownloadRecord.date(nil))
    }
}
