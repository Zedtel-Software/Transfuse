import AVFoundation
import XCTest
@testable import Transfuse

/// Decoding and helpers. These always run.
final class ServerAPIUnitTests: XCTestCase {
    func testParsesGoTimestamps() throws {
        let nanos = try XCTUnwrap(ServerDate.parse("2026-10-10T18:52:32.889123456Z"))
        XCTAssertEqual(nanos.timeIntervalSince1970, 1_791_658_352.889, accuracy: 0.001)
        let offset = try XCTUnwrap(ServerDate.parse("2026-10-10T14:52:32.5-04:00"))
        XCTAssertEqual(offset.timeIntervalSince1970, 1_791_658_352.5, accuracy: 0.001)
        let whole = try XCTUnwrap(ServerDate.parse("2026-10-10T18:52:32Z"))
        XCTAssertEqual(whole.timeIntervalSince1970, 1_791_658_352, accuracy: 0.001)
        XCTAssertNil(ServerDate.parse("yesterday"))
    }

    func testNormalisesAddresses() {
        XCTAssertEqual(TransfuseAPI.normalise("nas.local")?.absoluteString, "http://nas.local:8000")
        XCTAssertEqual(TransfuseAPI.normalise(" 192.168.1.20:9000/ ")?.absoluteString, "http://192.168.1.20:9000")
        XCTAssertEqual(TransfuseAPI.normalise("https://dvr.example.com")?.absoluteString, "https://dvr.example.com")
        XCTAssertNil(TransfuseAPI.normalise(""))
        XCTAssertNil(TransfuseAPI.normalise("ftp://nas.local"))
    }

    func testBuildsPlaylistURLWithToken() {
        let api = TransfuseAPI(baseURL: URL(string: "http://nas.local:8000")!, token: "abc")
        let json = Data(#"{"id":"r1","title":"T","start":"2026-10-10T18:00:00Z","durationSeconds":60,"status":"completed","target":"local","capturedSeconds":60,"bytes":10,"createdAt":"2026-10-10T18:00:00Z","playlistUrl":"/api/v1/recordings/r1/hls/index.m3u8"}"#.utf8)
        let recording = try! JSONDecoder.transfuse.decode(ServerRecording.self, from: json)
        XCTAssertEqual(api.playlistURL(for: recording)?.absoluteString, "http://nas.local:8000/api/v1/recordings/r1/hls/index.m3u8?token=abc")
    }

    func testDecodesRecordingAsTheServerWritesIt() throws {
        let json = Data("""
        {
          "id": "49c08d15870dcf1c", "title": "Smoke Test", "channelId": "f4068ddd8bd2", "channelName": "Test Channel",
          "streamUrl": "http://localhost:8765/live.m3u8", "start": "2026-10-10T18:52:32Z", "durationSeconds": 14,
          "status": "completed", "target": "local", "dir": "Smoke Test - 2026-10-10 1852 - 49c08d15870dcf1c",
          "capturedSeconds": 16, "bytes": 3948149, "commercials": [{"kind": "commercial", "start": 2.5, "end": 8}],
          "commercialStatus": "done", "createdAt": "2026-10-10T18:52:32.093118054Z",
          "startedAt": "2026-10-10T18:52:32.813455Z", "endedAt": "2026-10-10T18:52:47.059Z",
          "playlistUrl": "/api/v1/recordings/49c08d15870dcf1c/hls/index.m3u8", "somethingNew": true
        }
        """.utf8)
        let r = try JSONDecoder.transfuse.decode(ServerRecording.self, from: json)
        XCTAssertEqual(r.status, .completed)
        XCTAssertEqual(r.commercials?.first?.end, 8)
        XCTAssertTrue(r.hasVideo && r.isFinished)
        let unknown = try JSONDecoder.transfuse.decode(ServerRecording.Status.self, from: Data(#""archived""#.utf8))
        XCTAssertEqual(unknown, .unknown)
    }

    func testEncodesDatesGoCanRead() throws {
        let new = NewServerRecording(title: "News", channelId: "c", start: Date(timeIntervalSince1970: 1_791_658_352), durationSeconds: 60)
        let json = String(decoding: try JSONEncoder.transfuse.encode(new), as: UTF8.self)
        XCTAssertTrue(json.contains(#""start":"2026-10-10T18:52:32Z""#), json)
    }

    func testFormatsDurations() {
        XCTAssertEqual(DVRFormat.duration(16), "16s")
        XCTAssertEqual(DVRFormat.duration(52 * 60), "52m")
        XCTAssertEqual(DVRFormat.duration(75 * 60), "1h 15m")
        XCTAssertEqual(DVRFormat.hue("Apex One"), DVRFormat.hue("Apex One"))
    }
}

/// Against a running Diffuse. CI starts one (ios/scripts/server-fixture.sh) and passes
/// TEST_RUNNER_TRANSFUSE_TEST_SERVER / TEST_RUNNER_TRANSFUSE_TEST_PASSWORD; otherwise skipped.
final class ServerIntegrationTests: XCTestCase {
    private var address: String!
    private var password: String!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["TRANSFUSE_TEST_SERVER"], !server.isEmpty else {
            throw XCTSkip("Set TRANSFUSE_TEST_SERVER to run against a Diffuse server")
        }
        address = server
        password = env["TRANSFUSE_TEST_PASSWORD"] ?? ""
    }

    private func signedIn() async throws -> TransfuseAPI {
        var api = TransfuseAPI(baseURL: try XCTUnwrap(TransfuseAPI.normalise(address)), token: nil)
        api.token = try await api.login(password: password, client: "XCTest")
        return api
    }

    func testStatusAndSignIn() async throws {
        let anonymous = TransfuseAPI(baseURL: try XCTUnwrap(TransfuseAPI.normalise(address)), token: nil)
        let status = try await anonymous.status()
        XCTAssertEqual(status.product, "Diffuse")
        XCTAssertTrue(status.passwordRequired)
        XCTAssertFalse(status.signedIn)

        do {
            _ = try await anonymous.recordings()
            XCTFail("recordings without a token")
        } catch let error as ServerError {
            XCTAssertTrue(error.isUnauthorized)
        }

        let api = try await signedIn()
        let me = try await api.status()
        XCTAssertTrue(me.signedIn)
        XCTAssertNotNil(me.tuners)
        let channels = try await api.channels()
        let storage = try await api.storage()
        XCTAssertFalse(channels.isEmpty)
        XCTAssertFalse(storage.isEmpty)
    }

    func testFinishedRecordingPlaysInAVFoundation() async throws {
        let api = try await signedIn()
        let finished = try await api.recordings([.completed])
        let recording = try XCTUnwrap(finished.first, "the fixture records one programme")
        XCTAssertGreaterThan(recording.capturedSeconds, 5)
        let url = try XCTUnwrap(api.playlistURL(for: recording))

        let (data, _) = try await URLSession.shared.data(from: url)
        let playlist = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(playlist.hasPrefix("#EXTM3U"))
        XCTAssertTrue(playlist.contains("#EXT-X-ENDLIST"))
        XCTAssertTrue(playlist.contains(".ts?token="), "segments carry the token")

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, recording.capturedSeconds, accuracy: 2)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)
    }

    func testScheduleConflictAndCancel() async throws {
        let api = try await signedIn()
        let channels = try await api.channels()
        let channel = try XCTUnwrap(channels.first)
        let status = try await api.status()
        let tuners = try XCTUnwrap(status.tuners)
        let start = Date().addingTimeInterval(6 * 3600).rounded()
        var scheduled: [ServerRecording] = []
        for n in 0..<tuners {
            let r = try await api.schedule(NewServerRecording(title: "XCTest \(n)", channelId: channel.id, start: start, durationSeconds: 1800))
            XCTAssertEqual(r.status, .scheduled)
            XCTAssertEqual(r.start, start)
            XCTAssertEqual(r.channelName, channel.name)
            scheduled.append(r)
        }

        // Every tuner is taken then, so one more overlap is refused with the conflicts.
        do {
            _ = try await api.schedule(NewServerRecording(title: "XCTest Overlap", channelId: channel.id, start: start.addingTimeInterval(600), durationSeconds: 600))
            XCTFail("overlap should conflict")
        } catch let error as ServerError {
            XCTAssertTrue(error.isConflict, error.message)
            XCTAssertTrue(error.conflicts.contains { $0.recordings.contains(scheduled[0].id) })
        }

        for r in scheduled {
            let cancelled = try await api.cancel(r.id)
            XCTAssertEqual(cancelled.status, .cancelled)
        }
    }

    func testGuideAndScheduleFromIt() async throws {
        let api = try await signedIn()
        let channels = try await api.channels()
        let now = Date()
        let guide = try await api.guide(from: now.addingTimeInterval(-3600), to: now.addingTimeInterval(8 * 3600))
        XCTAssertFalse(guide.isEmpty, "the fixture imports an XMLTV guide")
        XCTAssertTrue(guide.allSatisfy { p in channels.contains { $0.id == p.channelId } }, "programmes map to channels by tvg-id")
        for channel in channels {
            XCTAssertTrue(guide.contains { $0.channelId == channel.id && $0.isOn(at: now) }, "\(channel.name) has a programme on now")
        }

        let later = try XCTUnwrap(guide.first { $0.start > now.addingTimeInterval(4.5 * 3600) && $0.title != "Harbor FC v Vale" })
        let recording = try await api.schedule(NewServerRecording(title: "", channelId: nil, programmeId: later.id, start: later.start,
                                                                  durationSeconds: 1, force: true))
        XCTAssertEqual(recording.programmeId, later.id)
        XCTAssertEqual(recording.title, later.title)
        XCTAssertEqual(recording.start, later.start)
        XCTAssertEqual(TimeInterval(recording.durationSeconds), later.stop.timeIntervalSince(later.start))
        XCTAssertEqual(recording.description, later.description)
        _ = try await api.cancel(recording.id)
    }

    func testLiveTV() async throws {
        let api = try await signedIn()
        let channels = try await api.channels()
        let apex = try XCTUnwrap(channels.first { $0.name == "Apex One" })
        let session = try await api.watchLive(channelID: apex.id)
        XCTAssertEqual(session.channelName, "Apex One")
        XCTAssertNil(session.recordingId)
        XCTAssertNotNil(session.viewer)

        let url = api.livePlaylistURL(for: session)
        let (data, _) = try await URLSession.shared.data(from: url)
        let playlist = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(playlist.contains("#EXT-X-PLAYLIST-TYPE:EVENT"), "rewindable live playlist")
        XCTAssertFalse(playlist.contains("#EXT-X-ENDLIST"))
        XCTAssertTrue(playlist.contains(".ts?token="))

        // Codemagic's virtual Macs cannot start audio in the simulator, so the player clock never moves there.
        if ProcessInfo.processInfo.environment["TRANSFUSE_NO_AUDIO"] != "1" {
            // HLS assets report no tracks on AVURLAsset; play it and watch the clock and the picture.
            let item = AVPlayerItem(url: url)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.play()
            var played = 0.0
            for _ in 0..<80 where played <= 1.5 {
                try await Task.sleep(for: .milliseconds(250))
                played = player.currentTime().seconds
            }
            XCTAssertGreaterThan(played, 1.5, "AVPlayer plays the live session")
            XCTAssertEqual(item.status, .readyToPlay, "player error: \(String(describing: item.error)); log: "
                           + (item.errorLog()?.events.map { "\($0.errorStatusCode) \($0.errorDomain) \($0.errorComment ?? "")" }.joined(separator: "; ") ?? "empty"))
            XCTAssertGreaterThan(item.presentationSize.width, 0, "video frames")
            player.pause()
        }

        try await api.keepAlive(session)
        try await api.leaveLive(session)
        do {
            try await api.keepAlive(session)
            XCTFail("the session should end when its only viewer leaves")
        } catch let error as ServerError {
            XCTAssertEqual(error.status, 410, error.message)
        }

        // Lumen Sports is being recorded by the fixture: watching shares the recording, no extra tuner.
        let lumen = try XCTUnwrap(channels.first { $0.name == "Lumen Sports" })
        let shared = try await api.watchLive(channelID: lumen.id)
        XCTAssertNotNil(shared.recordingId)
        try await api.leaveLive(shared)
    }

    func testSeriesRoundTrip() async throws {
        let api = try await signedIn()
        let channels = try await api.channels()
        let channel = try XCTUnwrap(channels.first)
        let series = try await api.scheduleSeries(NewServerSeries(
            title: "XCTest Weekly", channelId: channel.id, weekdays: [2, 4], startLocal: "05:30",
            durationSeconds: 900, timeZone: "America/Vancouver"))
        XCTAssertEqual(series.weekdays, [2, 4])
        let upcoming = try await api.recordings([.scheduled]).filter { $0.seriesId == series.id }
        XCTAssertEqual(upcoming.count, 1)
        try await api.cancelSeries(series.id)
        let after = try await api.recordings([.scheduled]).filter { $0.seriesId == series.id }
        XCTAssertTrue(after.isEmpty)
    }

    func testExportDownloads() async throws {
        let api = try await signedIn()
        let completed = try await api.recordings([.completed])
        let recording = try XCTUnwrap(completed.first)
        var export = try await api.startExport(recording.id, format: "mp4")
        for _ in 0..<60 where export.status != "ready" && export.status != "failed" {
            try await Task.sleep(for: .seconds(1))
            export = try await api.export(export.id)
        }
        XCTAssertEqual(export.status, "ready", export.error ?? "")
        let file = try await api.download(export, suggestedName: recording.title)
        let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int
        XCTAssertEqual(Int64(size ?? 0), export.bytes)
        let duration = try await AVURLAsset(url: file).load(.duration)
        XCTAssertEqual(duration.seconds, recording.capturedSeconds, accuracy: 2)
    }

    func testEventStreamDeliversChanges() async throws {
        let api = try await signedIn()
        let channels = try await api.channels()
        let channel = try XCTUnwrap(channels.first)
        let received = Task { () -> ServerRecording? in
            for try await recording in api.events() where recording.title == "XCTest Event" { return recording }
            return nil
        }
        try await Task.sleep(for: .seconds(1))
        let scheduled = try await api.schedule(NewServerRecording(title: "XCTest Event", channelId: channel.id,
                                                                  start: Date().addingTimeInterval(12 * 3600), durationSeconds: 60, force: true))
        let timeout = Task { try await Task.sleep(for: .seconds(10)); received.cancel() }
        let event = try await received.value
        timeout.cancel()
        XCTAssertEqual(event?.id, scheduled.id)
        _ = try await api.cancel(scheduled.id)
    }

    @MainActor
    func testConnectionLoadsTheDVR() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TransfuseTests"))
        defaults.removePersistentDomain(forName: "TransfuseTests")
        let connection = ServerConnection(defaults: defaults)
        XCTAssertEqual(connection.state, .notConfigured)

        do {
            try await connection.connect(to: address, password: "wrong")
            XCTFail("wrong password")
        } catch {
            XCTAssertEqual(connection.state, .needsPassword)
        }

        try await connection.connect(to: address, password: password)
        XCTAssertEqual(connection.state, .connected)
        XCTAssertFalse(connection.library.isEmpty)
        XCTAssertFalse(connection.channels.isEmpty)
        let video = try XCTUnwrap(connection.playable(connection.library[0]))
        XCTAssertNotNil(video.url)

        // Live TV: the lineup follows the guide, and Watch Live plays through a server session.
        XCTAssertEqual(connection.lineup.count, connection.channels.count)
        XCTAssertEqual(connection.lineupTimes.count, 5)
        let apex = try XCTUnwrap(connection.lineup.first { $0.name == "Apex One" })
        XCTAssertNotNil(apex.now?.serverID, "programme on now comes from the guide")
        XCTAssertGreaterThan(apex.progress, 0)
        let live = try await connection.watchLive(apex)
        XCTAssertTrue(live.isLive)
        XCTAssertNotNil(live.url)
        let session = try XCTUnwrap(live.liveSession)
        await connection.leave(session)

        // A second launch finds the server and token again.
        let relaunched = ServerConnection(defaults: defaults)
        XCTAssertEqual(relaunched.baseURL, connection.baseURL)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.state, .connected)

        await connection.disconnect()
        XCTAssertEqual(connection.state, .notConfigured)
        XCTAssertNil(defaults.string(forKey: "TransfuseServerURL"))
    }
}

private extension Date {
    /// Whole seconds, so it survives the round trip through RFC 3339 without fractions.
    func rounded() -> Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}
