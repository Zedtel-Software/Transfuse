import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TransfuseAPI

/// Writes MKVs, sane and otherwise. The frames hold made-up data behind a real frame's first bytes.
private struct MKVBuilder {
    enum Lacing { case none, xiph, ebml, fixed }

    var seconds = 20
    /// Milliseconds.
    var start = 0
    var clusterSeconds = 2
    var hasCues = true, hasDuration = true
    /// Added to where the index says each cluster is.
    var cueError = 0
    var unknownSizes = false
    var lacing = Lacing.none
    var stripped = false
    var audioCodec = "A_AAC", videoCodec = "V_MPEG4/ISO/AVC"
    var avcC: [UInt8] = [1, 100, 0, 30, 0xFF, 0xE1, 0, 4, 0x67, 100, 0, 30, 1, 0, 2, 0x68, 0xEE]
    var subtitles: [(at: Int, length: Int, text: String)] = []

    static let keyEvery = 2000, frame = 40

    static func size(_ n: Int) -> [UInt8] { [0x08] + big(n) }
    static func big(_ n: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(n >> $0 & 255) } }
    static func element(_ id: UInt32, _ body: [UInt8]) -> [UInt8] {
        Array(big(Int(id)).drop { $0 == 0 }) + size(body.count) + body
    }
    static func number(_ id: UInt32, _ value: Int) -> [UInt8] { element(id, big(value)) }
    static func text(_ id: UInt32, _ value: String) -> [UInt8] { element(id, Array(value.utf8)) }

    /// A picture: its time is in its data, so it can be found again.
    static func picture(_ ms: Int) -> [UInt8] {
        let first: UInt8 = ms % keyEvery == 0 ? 0x65 : 0x41
        let body = [first, 0x9A, 0x22] + big(ms) + [UInt8](repeating: 7, count: 300)
        return [0, 0, UInt8(body.count >> 8), UInt8(body.count & 255)] + body
    }
    /// When each sound frame plays: 1024 samples at 48 kHz, rounded to the millisecond as an MKV does.
    var soundTimes: [Int] { (0..<seconds * 1000 * 48 / 1024).map { ($0 * 1024 + 24) / 48 } }
    /// Sizes differ, so lacing has something to say.
    func sound(_ ms: Int) -> [UInt8] {
        let n = lacing == .fixed ? 100 : 60 + ms % 7 * 50
        return [0x21, 0x10] + Self.big(ms) + [UInt8](repeating: 9, count: n)
    }

    private func block(_ track: UInt8, _ relative: Int, _ flags: UInt8, _ data: [UInt8]) -> [UInt8] {
        Self.element(0xA3, [0x80 | track, UInt8(relative >> 8 & 255), UInt8(relative & 255), flags] + data)
    }

    private func laced(_ frames: [[UInt8]]) -> (UInt8, [UInt8]) {
        let all = Array(frames.joined()), count = UInt8(frames.count - 1)
        switch frames.count == 1 ? .none : lacing {
        case .none: return (0, all)
        case .fixed: return (4, [count] + all)
        case .xiph: return (2, [count] + frames.dropLast().flatMap { [UInt8](repeating: 255, count: $0.count / 255) + [UInt8($0.count % 255)] } + all)
        case .ebml:
            var sizes = [0x40 | UInt8(frames[0].count >> 8), UInt8(frames[0].count & 255)]
            for (a, b) in zip(frames, frames.dropFirst().dropLast()) {
                let v = b.count - a.count + 8191
                sizes += [0x40 | UInt8(v >> 8), UInt8(v & 255)]
            }
            return (6, [count] + sizes + all)
        }
    }

    func data() -> [UInt8] {
        typealias B = MKVBuilder
        let info = B.element(0x1549A966, B.number(0x2AD7B1, 1_000_000)
            + (hasDuration ? B.element(0x4489, withUnsafeBytes(of: Float(seconds * 1000).bitPattern.bigEndian) { Array($0) }) : []))
        let packing = stripped ? B.element(0x6D80, B.element(0x6240, B.element(0x5034, B.number(0x4254, 3) + B.element(0x4255, [0, 0])))) : []
        var tracks = B.element(0xAE, B.number(0xD7, 1) + B.number(0x83, 1) + B.text(0x86, videoCodec) + B.element(0x63A2, avcC)
            + B.number(0x23E383, 40_000_000) + B.element(0xE0, B.number(0xB0, 1920) + B.number(0xBA, 1080)) + packing)
        tracks += B.element(0xAE, B.number(0xD7, 2) + B.number(0x83, 2) + B.text(0x86, audioCodec) + B.element(0x63A2, [0x11, 0x90])
            + B.number(0x23E383, 21_333_333) + B.element(0xE1, B.element(0xB5, [0x47, 0x3B, 0x80, 0]) + B.number(0x9F, 2)))
        if !subtitles.isEmpty { tracks += B.element(0xAE, B.number(0xD7, 3) + B.number(0x83, 17) + B.text(0x86, "S_TEXT/UTF8")) }

        let times = soundTimes
        var clusters: [(time: Int, body: [UInt8])] = []
        for first in stride(from: 0, to: seconds * 1000, by: clusterSeconds * 1000) {
            var body = B.number(0xE7, first + start)
            for ms in stride(from: first, to: min(first + clusterSeconds * 1000, seconds * 1000), by: 40) {
                let picture = B.picture(ms)
                body += block(1, ms - first, ms % B.keyEvery == 0 ? 0x80 : 0, stripped ? Array(picture.dropFirst(2)) : picture)
                if lacing == .none {
                    for at in times where at >= ms && at < ms + 40 { body += block(2, at - first, 0x80, sound(at)) }
                } else {
                    for i in stride(from: 0, to: times.count, by: 4) where times[i] >= ms && times[i] < ms + 40 {
                        let (flags, data) = laced(times[i..<min(i + 4, times.count)].map(sound))
                        body += block(2, times[i] - first, 0x80 | flags, data)
                    }
                }
                for s in subtitles where s.at == ms {
                    body += B.element(0xA0, B.element(0xA1, [0x83, UInt8((ms - first) >> 8), UInt8((ms - first) & 255), 0] + Array(s.text.utf8)) + B.number(0x9B, s.length))
                }
            }
            clusters.append((first, body))
        }
        func cues(_ positions: [Int]) -> [UInt8] {
            guard hasCues else { return [] }
            var out: [UInt8] = []
            for (cluster, at) in zip(clusters, positions) {
                for ms in stride(from: cluster.time, to: min(cluster.time + clusterSeconds * 1000, seconds * 1000), by: B.keyEvery) {
                    out += B.element(0xBB, B.number(0xB3, ms + start) + B.element(0xB7, B.number(0xF7, 1) + B.number(0xF1, at + cueError)))
                }
            }
            return B.element(0x1C53BB6B, out)
        }
        let head = info + B.element(0x1654AE6B, tracks)
        var at = head.count + cues(clusters.map { _ in 0 }).count, positions: [Int] = []
        let written = clusters.map { cluster -> [UInt8] in
            unknownSizes ? [0x1F, 0x43, 0xB6, 0x75, 0x01, 255, 255, 255, 255, 255, 255, 255] + cluster.body : B.element(0x1F43B675, cluster.body)
        }
        for cluster in written { positions.append(at); at += cluster.count }
        return B.element(0x1A45DFA3, B.text(0x4282, "matroska")) + [0x18, 0x53, 0x80, 0x67, 0x01, 255, 255, 255, 255, 255, 255, 255]
            + head + cues(positions) + written.joined()
    }
}

private struct Bytes: ByteSource {
    var all: [UInt8]
    func size() async throws -> Int64 { Int64(all.count) }
    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        Array(all[min(Int(range.lowerBound), all.count)..<min(Int(range.upperBound), all.count)])
    }
}

final class MKVTests: XCTestCase {
    private func stream(_ bytes: [UInt8], sound: Int? = nil, duration: TimeInterval? = nil) async throws -> MKVStream {
        try await MKVStream(Bytes(all: bytes), sound: sound, duration: duration)
    }

    private func boxes(_ b: ArraySlice<UInt8>) -> [String: ArraySlice<UInt8>] {
        var out: [String: ArraySlice<UInt8>] = [:], at = b.startIndex
        while at + 8 <= b.endIndex {
            let size = b[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            out[String(decoding: b[at + 4..<at + 8], as: UTF8.self)] = b[at + 8..<at + size]
            at += size
        }
        return out
    }

    /// Every sample of a track, in all the pieces: when it's shown, in seconds, and its data.
    private func samples(_ stream: MKVStream, _ name: String, rate: Double) async throws -> [(time: Double, data: [UInt8])] {
        var out: [(Double, [UInt8])] = []
        for i in stream.pieces.indices {
            let reply = try await stream.reply(to: "\(name)-\(i).m4s")
            let all = boxes(try XCTUnwrap(reply).body[...]), part = boxes(boxes(all["moof"]!)["traf"]!)
            func value(_ b: ArraySlice<UInt8>, _ at: Int, _ n: Int) -> Int { b.dropFirst(at).prefix(n).reduce(0) { $0 << 8 | Int($1) } }
            var time = value(part["tfdt"]!, 4, 8), data = all["mdat"]!
            let run = part["trun"]!
            for s in 0..<value(run, 4, 4) {
                let size = value(run, 12 + s * 16 + 4, 4), offset = Int(Int32(truncatingIfNeeded: value(run, 12 + s * 16 + 12, 4)))
                out.append((Double(time + offset) / rate, Array(data.prefix(size))))
                data = data.dropFirst(size)
                time += value(run, 12 + s * 16, 4)
            }
        }
        return out
    }

    /// Plays all of it, and compares every frame with what was put in.
    private func check(_ builder: MKVBuilder, _ bytes: [UInt8]? = nil, rebuilt: Bool? = nil, line: UInt = #line) async throws {
        let stream = try await stream(bytes ?? builder.data())
        if let rebuilt { XCTAssertEqual(stream.indexWasRebuilt, rebuilt, line: line) }
        XCTAssertEqual(stream.duration, Double(builder.seconds), accuracy: 0.05, line: line)
        let pictures = try await samples(stream, "v", rate: 90000)
        XCTAssertEqual(pictures.map(\.data), stride(from: 0, to: builder.seconds * 1000, by: 40).map(MKVBuilder.picture), line: line)
        for (i, one) in pictures.enumerated() { XCTAssertEqual(one.time, Double(i) * 0.04, accuracy: 0.0005, line: line) }
        let sounds = try await samples(stream, "a0", rate: 48000)
        XCTAssertEqual(sounds.map(\.data), builder.soundTimes.map(builder.sound), line: line)
        for (i, one) in sounds.enumerated() { XCTAssertEqual(one.time, Double(i * 1024) / 48000, accuracy: 0.0001, line: line) }
    }

    func testAnOrdinaryFile() async throws {
        try await check(MKVBuilder(), rebuilt: false)
    }

    func testFilesWithoutAUsableIndex() async throws {
        try await check(MKVBuilder(hasCues: false), rebuilt: true)
        try await check(MKVBuilder(hasCues: false, hasDuration: false), rebuilt: true)
        try await check(MKVBuilder(cueError: 333), rebuilt: true)
        try await check(MKVBuilder(cueError: 1 << 30), rebuilt: true)
        // As a live recording leaves it.
        try await check(MKVBuilder(hasCues: false, hasDuration: false, unknownSizes: true), rebuilt: true)
    }

    func testKeyframesInTheMiddleOfClusters() async throws {
        try await check(MKVBuilder(clusterSeconds: 10), rebuilt: false)
        try await check(MKVBuilder(clusterSeconds: 7, hasCues: false))
    }

    func testPackedFrames() async throws {
        for lacing in [MKVBuilder.Lacing.xiph, .ebml, .fixed] { try await check(MKVBuilder(lacing: lacing)) }
        try await check(MKVBuilder(stripped: true))
    }

    func testAClockThatStartsLate() async throws {
        try await check(MKVBuilder(start: 7_200_000, hasDuration: false))
    }

    func testJunkInFrontAndAnotherFileBehind() async throws {
        let file = MKVBuilder().data()
        try await check(MKVBuilder(), [UInt8](repeating: 0x55, count: 5000) + file)
        try await check(MKVBuilder(), file + file)
    }

    func testADownloadThatStoppedPlaysUpToThere() async throws {
        let file = MKVBuilder().data()
        let stream = try await stream(Array(file[..<(file.count / 2)]))
        XCTAssertEqual(stream.duration, 10, accuracy: 0.5)
        let pictures = try await samples(stream, "v", rate: 90000)
        XCTAssertEqual(pictures.first?.data, MKVBuilder.picture(0))
        XCTAssertGreaterThan(pictures.count, 230)
    }

    func testDamageCostsOnlyWhatItHit() async throws {
        var file = MKVBuilder().data()
        let hit = file.count * 2 / 5
        for i in hit..<hit + 2000 { file[i] = UInt8(truncatingIfNeeded: i &* 31 &+ 17) }
        let stream = try await stream(file)
        XCTAssertEqual(stream.duration, 20, accuracy: 0.05)
        let pictures = try await samples(stream, "v", rate: 90000)
        XCTAssertGreaterThan(pictures.count, 400)
        // What's left is still at its own time.
        for one in pictures where one.data.count == 311 && one.data[4...6].elementsEqual(one.data[4] == 0x65 ? [0x65, 0x9A, 0x22] : [0x41, 0x9A, 0x22]) {
            XCTAssertEqual(one.time, Double(one.data[7..<11].reduce(0) { $0 << 8 | Int($1) }) / 1000, accuracy: 0.0005)
        }
        XCTAssertEqual(pictures.last?.data, MKVBuilder.picture(19960))
    }

    func testWhatTheServerHasToConvert() async throws {
        func refusal(_ bytes: [UInt8]) async -> MKVError? {
            do { _ = try await stream(bytes); return nil } catch { return error as? MKVError }
        }
        var ten = MKVBuilder()
        ten.avcC[1] = 110
        let tenBit = await refusal(ten.data()), dts = await refusal(MKVBuilder(audioCodec: "A_DTS").data())
        XCTAssertEqual(tenBit, .unsupported("10-bit H.264"))
        XCTAssertEqual(dts, .unsupported("A_DTS"))
        let vp9 = await refusal(MKVBuilder(videoCodec: "V_VP9").data()), empty = await refusal([]), text = await refusal(Array("hello".utf8))
        XCTAssertEqual(vp9, .unsupported("V_VP9"))
        XCTAssertEqual(empty, .notMatroska)
        XCTAssertEqual(text, .notMatroska)
    }

    /// Whatever is in the file, the app must not crash or hang on it.
    func testRandomDamageNeverCrashes() async throws {
        let whole = MKVBuilder(seconds: 6, lacing: .ebml, subtitles: [(1000, 2000, "Hi")]).data()
        var seed: UInt64 = 1
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % n
        }
        for _ in 0..<150 {
            var file = whole
            for _ in 0...random(12) {
                let at = random(random(2) == 0 ? 600 : file.count)
                if random(4) == 0 { file.removeSubrange(at..<min(at + 1 + random(500), file.count)) } else { file[at] = [0, 0xFF, 1, UInt8(random(256))][random(4)] }
            }
            guard let stream = try? await stream(file) else { continue }
            for i in stream.pieces.indices {
                for name in ["v-\(i).m4s", "a0-\(i).m4s", "s0-\(i).vtt"] { _ = try? await stream.reply(to: name) }
            }
        }
    }

    func testSubtitles() async throws {
        let builder = MKVBuilder(subtitles: [(1000, 2000, "One & <i>two</i>"), (3000, 9000, "Long"), (18000, 1000, "Late")])
        let stream = try await stream(builder.data())
        XCTAssertEqual(stream.pieces.count, 5)
        func words(_ i: Int) async throws -> String { String(decoding: try await XCTUnwrapAsync(stream.reply(to: "s0-\(i).vtt")).body, as: UTF8.self) }
        let first = try await words(0), second = try await words(1), last = try await words(4)
        XCTAssertTrue(first.contains("00:00:01.000 --> 00:00:03.000\nOne &amp; <i>two</i>"))
        XCTAssertTrue(second.contains("00:00:03.000 --> 00:00:12.000\nLong"))
        XCTAssertTrue(last.contains("Late"))
        XCTAssertFalse(last.contains("Long"))
    }

    func testSubtitleText() {
        func text(_ s: String, _ codec: String = "S_TEXT/UTF8") -> String? { MKVSubtitles.text(Array(s.utf8), codec: codec) }
        XCTAssertEqual(text("A\r\n\r\n<font color=\"red\">B</font> < C"), "A\nB &lt; C")
        XCTAssertEqual(text("1,0,Default,,0,0,0,,{\\an8}Well, yes\\NNo", "S_TEXT/ASS"), "Well, yes\nNo")
        XCTAssertNil(text("1,0,Default,,0,0,0,,{\\p1}m 0 0 l 5 5", "S_TEXT/ASS"))
        XCTAssertNil(text("  \n"))
    }

    func testPlaylists() async throws {
        let stream = try await stream(MKVBuilder(subtitles: [(0, 1000, "x")]).data())
        let master = String(decoding: try await XCTUnwrapAsync(stream.reply(to: "master.m3u8")).body, as: UTF8.self)
        XCTAssertTrue(master.contains("CODECS=\"avc1.64001E,mp4a.40.2\",RESOLUTION=1920x1080"))
        XCTAssertTrue(master.contains("TYPE=SUBTITLES"))
        let video = String(decoding: try await XCTUnwrapAsync(stream.reply(to: "v.m3u8")).body, as: UTF8.self)
        XCTAssertEqual(video.components(separatedBy: "#EXTINF").count - 1, stream.pieces.count)
        XCTAssertTrue(video.hasSuffix("#EXT-X-ENDLIST\n"))
        for missing in ["", "v", "a7.m3u8", "v-999.m4s", "v--1.m4s", "../x.m4s", "s0.mp4"] {
            let reply = try await stream.reply(to: missing)
            XCTAssertNil(reply, missing)
        }
    }

    func testTheServerOnTheDevice() async throws {
        let stream = try await stream(MKVBuilder().data())
        let url = try MKVServer.shared.open(stream)
        XCTAssertEqual(url.host, "127.0.0.1")
        let piece = url.deletingLastPathComponent().appendingPathComponent("v-1.m4s")
        let (whole, answer) = try await URLSession.shared.data(from: piece)
        let expected = try await stream.reply(to: "v-1.m4s")
        XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual([UInt8](whole), expected?.body)
        var request = URLRequest(url: piece)
        request.setValue("bytes=10-19", forHTTPHeaderField: "Range")
        let (part, partly) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((partly as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(part, whole[10..<20])
        // Without the stream's own address there's nothing.
        let other = URL(string: "http://127.0.0.1:\(url.port!)/\(UUID().uuidString)/master.m3u8")!
        let (_, refused) = try await URLSession.shared.data(from: other)
        XCTAssertEqual((refused as? HTTPURLResponse)?.statusCode, 404)
        MKVServer.shared.close(url)
        let (_, closed) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((closed as? HTTPURLResponse)?.statusCode, 404)
    }

    func testWhichJellyfinFilesAreReadHere() throws {
        func source(_ container: String, _ video: String, _ audio: String, bitrate: Int = 10_000_000) throws -> JellyfinMediaSource {
            try JSONDecoder.jellyfin.decode(JellyfinMediaSource.self, from: Data("""
            {"Id":"a","Container":"\(container)","SupportsDirectPlay":false,"SupportsDirectStream":false,"Bitrate":\(bitrate),
             "MediaStreams":[{"Type":"Video","Index":0,"Codec":"\(video)"},{"Type":"Audio","Index":1,"Codec":"\(audio)"}]}
            """.utf8))
        }
        func plays(_ s: JellyfinMediaSource, max: Int = 20_000_000) -> Bool { JellyfinAPI.playsUnwrapped(s, audioIndex: 1, maxBitrate: max) }
        XCTAssertTrue(plays(try source("mkv", "hevc", "eac3")))
        XCTAssertTrue(plays(try source("matroska,webm", "h264", "aac")))
        XCTAssertFalse(plays(try source("mkv", "hevc", "truehd")))
        XCTAssertFalse(plays(try source("mkv", "vp9", "aac")))
        XCTAssertFalse(plays(try source("avi", "h264", "aac")))
        // A lower quality was asked for, so the server makes it smaller.
        XCTAssertFalse(plays(try source("mkv", "h264", "aac"), max: 4_000_000))
    }

    private func XCTUnwrapAsync<T>(_ value: T?) throws -> T { try XCTUnwrap(value) }
}
