import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TransfuseAPI

final class ServerExtrasUnitTests: XCTestCase {
    func testSeriesPatchSendsOnlyChanges() throws {
        let patch = ServerSeriesPatch(startLocal: "21:30", target: "", keepLatest: 3)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: Any]
        XCTAssertEqual(json?.count, 3)
        XCTAssertEqual(json?["startLocal"] as? String, "21:30")
        XCTAssertEqual(json?["target"] as? String, "", "an empty target is sent: it clears the series' storage")
        XCTAssertEqual(json?["keepLatest"] as? Int, 3)
    }
}

/// The app's client against a running Transfuse Server:
/// TRANSFUSE_TEST_SERVER=http://127.0.0.1:8124 TRANSFUSE_TEST_PASSWORD=pw
/// TRANSFUSE_TEST_STORAGE_DIR=/srv/nas (an existing folder on the server's machine).
final class ServerExtrasIntegrationTests: XCTestCase {
    private func signedIn() async throws -> TransfuseAPI {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["TRANSFUSE_TEST_SERVER"], let base = TransfuseAPI.normalise(address) else {
            throw XCTSkip("Set TRANSFUSE_TEST_SERVER")
        }
        var api = TransfuseAPI(baseURL: base)
        let status = try await api.status()
        XCTAssertEqual(status.id?.count, 16, "servers have a stable id (also in their Bonjour TXT record)")
        api.token = try await api.login(password: env["TRANSFUSE_TEST_PASSWORD"] ?? "", client: "Checks")
        return api
    }

    func testAddCheckAndRemoveStorage() async throws {
        let api = try await signedIn()
        guard let folder = ProcessInfo.processInfo.environment["TRANSFUSE_TEST_STORAGE_DIR"] else {
            throw XCTSkip("Set TRANSFUSE_TEST_STORAGE_DIR")
        }
        let info = try await api.rcloneInfo()
        if info.available {
            let smb = try XCTUnwrap(info.backends.first { $0.type == "smb" })
            XCTAssertEqual(smb.fields.first?.key, "host")
            XCTAssertEqual(smb.fields.first { $0.key == "pass" }?.secret, true)
        }

        // A folder that doesn't exist is refused with the server's reason.
        do {
            _ = try await api.addStorage(NewServerStorage(name: "Nowhere", kind: "path", path: folder + "/missing/dvr"))
            XCTFail("a missing folder should be refused")
        } catch let error as ServerError {
            XCTAssertEqual(error.status, 400)
            XCTAssertTrue(error.message.contains("mounted"), error.message)
        }

        let added = try await api.addStorage(NewServerStorage(name: "Checks NAS", kind: "path", path: folder))
        XCTAssertTrue(added.online)
        XCTAssertEqual(added.removable, true)
        XCTAssertEqual(added.path, folder)
        let listed = try await api.storage()
        XCTAssertTrue(listed.contains { $0.id == added.id })

        let active = try await api.setActiveStorage(added.id)
        XCTAssertEqual(active.first { $0.active }?.id, added.id)
        let checked = try await api.checkStorage(added.id)
        XCTAssertTrue(checked.online)
        XCTAssertGreaterThan(checked.totalBytes, 0)

        try await api.deleteStorage(added.id)
        let after = try await api.storage()
        XCTAssertFalse(after.contains { $0.id == added.id })
        XCTAssertEqual(after.first { $0.active }?.id, "local", "removing the active target goes back to the Local DVR")
    }

    /// With TRANSFUSE_TEST_PUBLIC_URL, the server was started with that --public-url.
    func testPublicAddress() async throws {
        let api = try await signedIn()
        guard let expected = ProcessInfo.processInfo.environment["TRANSFUSE_TEST_PUBLIC_URL"] else { throw XCTSkip("Set TRANSFUSE_TEST_PUBLIC_URL") }
        let status = try await api.status(timeout: 3)
        XCTAssertEqual(status.publicUrl, expected)
        XCTAssertNotNil(status.httpsPort)
    }

    func testDeviceRegistration() async throws {
        let api = try await signedIn()
        let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let saved = try await api.registerDevice(ServerDevice(token: token, environment: "development", name: "Checks", profile: "Alex",
                                                              events: ["finished", "failed"]))
        XCTAssertEqual(saved.token, token)
        XCTAssertEqual(saved.events ?? [], ["finished", "failed"])
        let status = try await api.status()
        if status.pushNotifications != true {
            // Without an APNs key the test button explains why nothing was sent.
            do {
                try await api.testDevice(token)
                XCTFail("a server without push can't send a test")
            } catch let error as ServerError {
                XCTAssertEqual(error.status, 502)
                XCTAssertTrue(error.message.contains("push"), error.message)
            }
        }
        try await api.deleteDevice(token)
    }

    func testSeriesEditingAndProfiles() async throws {
        let api = try await signedIn()
        let created = try await api.scheduleSeries(NewServerSeries(title: "Checks Series", channelId: nil, streamUrl: "http://203.0.113.9/live.m3u8",
                                                                   weekdays: [1, 3], startLocal: "20:00", durationSeconds: 1800,
                                                                   timeZone: "America/Toronto", profile: "Alex", keepLatest: 5))
        do {
            XCTAssertEqual(created.profile, "Alex")
            XCTAssertEqual(created.keepLatest, 5)
            let edited = try await api.updateSeries(created.id, ServerSeriesPatch(title: "Checks Series (edited)", weekdays: [2], startLocal: "21:15",
                                                                                  profile: "", keepLatest: 0))
            XCTAssertEqual(edited.title, "Checks Series (edited)")
            XCTAssertEqual(edited.weekdays, [2])
            XCTAssertEqual(edited.startLocal, "21:15")
            XCTAssertNil(edited.profile)
            XCTAssertNil(edited.keepLatest)
            XCTAssertEqual(edited.durationSeconds, 1800, "fields not sent are kept")

            // Its next episode moved to Tuesday 21:15 Toronto time, and is everyone's now.
            let episodes = try await api.recordings([.scheduled]).filter { $0.seriesId == created.id }
            XCTAssertEqual(episodes.count, 1)
            var toronto = Calendar(identifier: .gregorian)
            toronto.timeZone = TimeZone(identifier: "America/Toronto")!
            let parts = toronto.dateComponents([.weekday, .hour, .minute], from: try XCTUnwrap(episodes.first).start)
            XCTAssertEqual(parts.weekday, 3) // Tuesday
            XCTAssertEqual(parts.hour, 21)
            XCTAssertEqual(parts.minute, 15)
            XCTAssertNil(episodes.first?.profile)

            // Recordings move between profiles.
            let id = try XCTUnwrap(episodes.first?.id)
            let mine = try await api.setProfile("Sam", forRecording: id)
            XCTAssertEqual(mine.profile, "Sam")

            do {
                _ = try await api.updateSeries(created.id, ServerSeriesPatch(channelId: "no-such-channel"))
                XCTFail("an unknown channel should be refused")
            } catch let error as ServerError {
                XCTAssertEqual(error.status, 400)
            }
        } catch {
            try? await api.cancelSeries(created.id)
            throw error
        }
        try await api.cancelSeries(created.id)
        let after = try await api.series().first { $0.id == created.id }
        XCTAssertEqual(after?.isActive, false)
    }
}
