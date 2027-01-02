import Foundation

/// An MKV as an HLS stream: playlists, and pieces of MP4 made from the file when they're asked for. The
/// video and sound are passed on untouched.
actor MKVStream {
    struct Piece: Sendable {
        /// Nanoseconds in the file's clock.
        var start: Int64
        var end: Int64
        var position: Int64
        /// Where the next one's cluster starts.
        var next: Int64
    }
    struct Sound: Sendable {
        var track: MKVTrack
        var format: AudioFormat
        /// When the track's first frame plays, in the file's clock: frames are counted from there.
        var first: Int64
    }
    struct Reply: Sendable, Equatable {
        var type: String
        var body: [UInt8]
    }

    private static let clock = 90000
    /// Nanoseconds. Short, so a skip has little to load; never shorter than the file's keyframes allow.
    private static let shortest: Int64 = 3_000_000_000

    nonisolated let source: CachedSource
    nonisolated let header: MKVHeader
    nonisolated let video: MKVTrack
    nonisolated let videoFormat: VideoFormat
    nonisolated let sounds: [Sound]
    /// For each of `sounds` and `subtitles`, its place among all the file's sound or subtitle tracks.
    nonisolated let soundPlaces: [Int]
    nonisolated let subtitlePlaces: [Int]
    nonisolated let subtitles: [MKVTrack]
    nonisolated let pieces: [Piece]
    nonisolated let indexWasRebuilt: Bool
    /// Which sound plays at first, by its place in `sounds`.
    nonisolated let startingSound: Int

    /// Seconds.
    nonisolated var duration: TimeInterval { Double(pieces.last!.end - pieces[0].start) / 1e9 }

    private struct Cut: Sendable {
        var frames: [UInt64: [MKVFrame]]
        var bytes: Int
    }
    private var cuts: [Int: Cut] = [:]
    private var cutting: [Int: Task<Cut, Error>] = [:]
    private var recent: [Int] = []
    private var spoken: [UInt64: Set<MKVSubtitles.Cue>] = [:]

    /// `sound`: which of the file's sound tracks (counted among them) to start with; nil for its own choice.
    /// `duration`: seconds, as known from elsewhere, for files that don't say.
    init(_ raw: any ByteSource, sound: Int? = nil, duration: TimeInterval? = nil) async throws {
        let size = try await raw.size()
        let source = CachedSource(raw, size: size)
        let header = try await MKVHeader.read(source)
        guard let video = header.video else { throw MKVError.unsupported("a file without video") }
        self.source = source
        self.header = header
        self.video = video

        // The first frame of each track says what its settings left out.
        let audio = header.tracks.filter { $0.kind == .audio }
        var firsts: [UInt64: MKVFrame] = [:]
        var walk = MKVBlocks(source, scale: header.scale, tracks: [video] + audio, from: header.firstCluster)
        while firsts.count < audio.count + 1, walk.position < header.firstCluster + 24 << 20, let block = try await walk.next() {
            if let frame = block.frames.first, firsts[frame.track] == nil { firsts[frame.track] = frame }
        }
        videoFormat = try VideoFormat(video, firstKey: firsts[video.number]?.data)
        var sounds: [Sound] = [], places: [Int] = [], starting: Int?, refusal: Error?
        let wanted: Int = sound ?? audio.firstIndex { $0.isDefault && $0.isEnabled } ?? 0
        for (index, track) in audio.enumerated() {
            do {
                guard let first = firsts[track.number] else { throw MKVError.damaged("a silent sound track") }
                let format = try AudioFormat(track, first: first.data)
                if index == wanted { starting = sounds.count }
                sounds.append(Sound(track: track, format: format, first: first.time))
                places.append(index)
            } catch {
                if index == wanted { refusal = error }
            }
        }
        if let refusal { throw refusal }
        self.sounds = sounds
        soundPlaces = places
        startingSound = starting ?? 0
        let words = header.tracks.filter { $0.kind == .subtitle }
        subtitlePlaces = words.indices.filter { MKVSubtitles.canRead(words[$0].codec) && !words[$0].isEncrypted && words[$0].packing != .other }
        subtitles = subtitlePlaces.map { words[$0] }

        let index = try await MKVIndex.find(source, header, videoFormat, duration: duration.map { Int64($0 * 1e9) })
        indexWasRebuilt = index.wasRebuilt
        pieces = Self.pieces(index, fileSize: size)
    }

    static func pieces(_ index: MKVIndex, fileSize: Int64) -> [Piece] {
        var starts: [MKVHeader.Cue] = []
        for point in index.points where starts.last.map({ point.time - $0.time >= shortest }) ?? true { starts.append(point) }
        // No tiny piece at the end.
        if starts.count > 1, index.end - starts.last!.time < 500_000_000 { starts.removeLast() }
        return starts.enumerated().map { i, start in
            let next = i + 1 < starts.count ? starts[i + 1] : nil
            return Piece(start: start.time, end: next?.time ?? max(index.end, start.time + 1_000_000), position: start.position,
                         next: next?.position ?? fileSize)
        }
    }

    // MARK: What the player asks for

    /// Answers a path such as "master.m3u8", "v.m3u8", "a1.mp4" or "a1-25.m4s". nil: there's no such thing.
    func reply(to path: String) async throws -> Reply? {
        let text = { (body: String) in Reply(type: "application/vnd.apple.mpegurl", body: Array(body.utf8)) }
        if path == "master.m3u8" { return text(master) }
        guard let dot = path.lastIndex(of: "."), let kind = path.first else { return nil }
        let suffix = path[path.index(after: dot)...], parts = path[..<dot].dropFirst().split(separator: "-", omittingEmptySubsequences: false)
        let track = Int(parts.first ?? "") ?? 0
        guard track >= 0, kind == "v" || (kind == "a" && track < sounds.count) || (kind == "s" && track < subtitles.count) else { return nil }
        let name = "\(kind)\(kind == "v" ? "" : String(track))"
        if parts.count < 2 {
            if suffix == "m3u8" { return text(playlist(name)) }
            guard suffix == "mp4" else { return nil }
            switch kind {
            case "v": return Reply(type: "video/mp4", body: FragmentedMP4.videoHeader(video, videoFormat, timescale: Self.clock))
            case "a": return Reply(type: "audio/mp4", body: FragmentedMP4.audioHeader(sounds[track].format))
            default: return nil
            }
        }
        guard let index = Int(parts[1]), pieces.indices.contains(index) else { return nil }
        let cut = try await cut(index)
        if index + 1 < pieces.count { prepare(index + 1) }
        switch kind {
        case "v": return Reply(type: "video/mp4", body: try picture(cut, index))
        case "a": return Reply(type: "audio/mp4", body: sound(cut, sounds[track], index))
        default: return Reply(type: "text/vtt", body: Array(words(cut, subtitles[track], index).utf8))
        }
    }

    private var master: String {
        var out = "#EXTM3U\n#EXT-X-VERSION:7\n"
        var used: Set<String> = []
        func name(_ track: MKVTrack, _ fallback: String) -> String {
            let clean = (track.name.flatMap { $0.isEmpty ? nil : $0 } ?? (track.language == "und" ? "" : track.language)).replacingOccurrences(of: "\"", with: "'")
                .components(separatedBy: .newlines).joined(separator: " ")
            let base = clean.isEmpty ? fallback : clean
            var name = base, n = 2
            while !used.insert(name).inserted { name = "\(base) \(n)"; n += 1 }
            return name
        }
        func language(_ track: MKVTrack) -> String {
            track.language.isEmpty || track.language == "und" || track.language.contains("\"") ? "" : ",LANGUAGE=\"\(track.language)\""
        }
        for (i, sound) in sounds.enumerated() {
            let on = i == startingSound ? "YES" : "NO"
            out += "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",NAME=\"\(name(sound.track, "Sound \(i + 1)"))\"\(language(sound.track))"
                + ",DEFAULT=\(on),AUTOSELECT=\(on),CHANNELS=\"\(sound.format.channels)\",URI=\"a\(i).m3u8\"\n"
        }
        used = []
        for (i, track) in subtitles.enumerated() {
            out += "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"s\",NAME=\"\(name(track, "Subtitles \(i + 1)"))\"\(language(track))"
                + ",DEFAULT=NO,AUTOSELECT=NO,FORCED=\(track.isForced ? "YES" : "NO"),URI=\"s\(i).m3u8\"\n"
        }
        var codecs = [videoFormat.name]
        for sound in sounds where !codecs.contains(sound.format.name) { codecs.append(sound.format.name) }
        let average = Int(Double(source.size) * 8 / max(duration, 1))
        out += "#EXT-X-STREAM-INF:BANDWIDTH=\(average * 2),AVERAGE-BANDWIDTH=\(average),CODECS=\"\(codecs.joined(separator: ","))\""
            + ",RESOLUTION=\(video.width)x\(video.height),VIDEO-RANGE=\(video.transfer == 16 ? "PQ" : video.transfer == 18 ? "HLG" : "SDR")"
        if let each = video.frameDuration { out += String(format: ",FRAME-RATE=%.3f", 1e9 / Double(each)) }
        if !sounds.isEmpty { out += ",AUDIO=\"a\"" }
        if !subtitles.isEmpty { out += ",SUBTITLES=\"s\"" }
        return out + ",CLOSED-CAPTIONS=NONE\nv.m3u8\n"
    }

    private func playlist(_ name: String) -> String {
        let longest = pieces.map { $0.end - $0.start }.max() ?? 0
        let isText = name.hasPrefix("s")
        var out = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int((Double(longest) / 1e9).rounded(.up)))\n#EXT-X-PLAYLIST-TYPE:VOD\n"
        if !isText { out += "#EXT-X-MAP:URI=\"\(name).mp4\"\n" }
        for (i, piece) in pieces.enumerated() {
            out += String(format: "#EXTINF:%.5f,\n", Double(piece.end - piece.start) / 1e9) + "\(name)-\(i).\(isText ? "vtt" : "m4s")\n"
        }
        return out + "#EXT-X-ENDLIST\n"
    }

    // MARK: Cutting the file

    /// Reads a piece of the file once, for all its tracks.
    private func cut(_ index: Int) async throws -> Cut {
        if let known = cuts[index] {
            recent.removeAll { $0 == index }
            recent.append(index)
            return known
        }
        let task = cutting[index] ?? Task { try await read(index) }
        cutting[index] = task
        do {
            let cut = try await task.value
            if cutting[index] != nil {
                cutting[index] = nil
                keep(cut, index)
            }
            return cut
        } catch {
            cutting[index] = nil
            throw error
        }
    }

    private func prepare(_ index: Int) {
        let piece = pieces[index]
        Task { await source.prefetch(piece.position..<min(piece.next, piece.position + 48 << 20)) }
    }

    private func keep(_ cut: Cut, _ index: Int) {
        cuts[index] = cut
        recent.append(index)
        while recent.count > 1, recent.count > 6 || recent.reduce(0, { $0 + (cuts[$1]?.bytes ?? 0) }) > 64 << 20 {
            cuts[recent.removeFirst()] = nil
        }
        for track in subtitles {
            for frame in cut.frames[track.number] ?? [] {
                guard let text = MKVSubtitles.text(frame.data, codec: track.codec) else { continue }
                let start = frame.time - pieces[0].start
                spoken[track.number, default: []].insert(.init(start: start, end: start + (frame.duration ?? 4_000_000_000), text: text))
            }
        }
    }

    /// From the keyframe a piece starts with up to the next piece's. Both sides of a cut use the same rule,
    /// so every frame ends up in exactly one piece, wherever in its cluster the keyframe is.
    private nonisolated func read(_ index: Int) async throws -> Cut {
        let piece = pieces[index]
        await source.prefetch(piece.position..<min(piece.next, piece.position + 48 << 20))
        var walk = MKVBlocks(source, scale: header.scale, tracks: [video] + sounds.map(\.track) + subtitles, from: piece.position)
        var out = Cut(frames: [:], bytes: 0), started = false
        let isLast = index == pieces.count - 1
        walking: while let block = try await walk.next() {
            if let frame = block.frames.first, frame.track == video.number, videoFormat.startsHere(frame.data, marked: frame.isKey) {
                if !started { started = frame.time >= piece.start - 1_000_000 }
                else if !isLast, block.position >= piece.next, frame.time >= piece.end - 1_000_000 { break walking }
            }
            guard started || (index == 0 && block.frames.first?.track != video.number) else { continue }
            for frame in block.frames {
                out.frames[frame.track, default: []].append(frame)
                out.bytes += frame.data.count
            }
            if out.bytes > 400 << 20 { throw MKVError.damaged("a stretch without keyframes") }
        }
        return out
    }

    // MARK: Writing the pieces

    private func picture(_ cut: Cut, _ index: Int) throws -> [UInt8] {
        guard let frames = cut.frames[video.number], !frames.isEmpty else { throw MKVError.damaged("no picture at \(pieces[index].start / 1_000_000_000) s") }
        let base = pieces[0].start
        let shown = frames.map { Self.ticks(max($0.time - base, 0), Self.clock) }
        // The file only says when frames are shown. They're decoded in the order they're stored, at the same
        // times in rising order.
        var decoded = shown.sorted()
        for i in decoded.indices.dropFirst() where decoded[i] <= decoded[i - 1] { decoded[i] = decoded[i - 1] + 1 }
        let usual = video.frameDuration.map { Self.ticks($0, Self.clock) }
            ?? (decoded.count > 1 ? (decoded.last! - decoded[0]) / (decoded.count - 1) : Self.clock / 25)
        let samples = frames.indices.map { i in
            FragmentedMP4.Sample(data: videoFormat.packed(frames[i].data),
                                 duration: i + 1 < decoded.count ? decoded[i + 1] - decoded[i] : max(usual, 1),
                                 offset: shown[i] - decoded[i],
                                 isKey: videoFormat.startsHere(frames[i].data, marked: frames[i].isKey))
        }
        return FragmentedMP4.fragment(samples, time: decoded[0], number: index + 1)
    }

    private func sound(_ cut: Cut, _ sound: Sound, _ index: Int) -> [UInt8] {
        let format = sound.format, base = pieces[0].start
        // The file rounds times to a millisecond or so. Frames follow each other exactly, so count them from
        // the first one, unless that's too far off to be rounding.
        let slack = Self.ticks(max(header.scale, 1_000_000) * 2, format.rate)
        let origin = Self.ticks(sound.first - base, format.rate)
        func exact(_ time: Int64) -> Int {
            let at = Self.ticks(time - base, format.rate)
            let count = Int((Double(at - origin) / Double(format.samples)).rounded())
            let counted = origin + count * format.samples
            return abs(counted - at) <= slack ? counted : at
        }
        var samples: [FragmentedMP4.Sample] = [], time = 0, next = 0
        for frame in cut.frames[sound.track.number] ?? [] {
            var at = exact(frame.time)
            if at < 0 { continue }
            if samples.isEmpty { time = at } else if abs(at - next) <= slack * 4 { at = next } else if at > next {
                // Silence: the frame before it lasts until this one.
                samples[samples.count - 1].duration += at - next
            } else { continue }
            samples.append(.init(data: format.packed(frame.data), duration: format.samples))
            next = at + format.samples
        }
        if samples.isEmpty { time = Self.ticks(pieces[index].start - base, format.rate) }
        return FragmentedMP4.fragment(samples, time: time, number: index + 1)
    }

    /// Every subtitle that shows during the piece, also one that began in an earlier piece.
    private func words(_ cut: Cut, _ track: MKVTrack, _ index: Int) -> String {
        let base = pieces[0].start, start = pieces[index].start - base, end = pieces[index].end - base
        return MKVSubtitles.webVTT((spoken[track.number] ?? []).filter { $0.start < end && $0.end > start })
    }

    private static func ticks(_ time: Int64, _ rate: Int) -> Int {
        let whole = time / 1_000_000_000, rest = time % 1_000_000_000
        return Int(whole) * rate + Int((Double(rest) * Double(rate) / 1e9).rounded())
    }
}
