import Foundation

/// Reads the elements Matroska files are made of. Sizes that run past the end are cut short, as in a
/// download that never finished.
struct EBML {
    struct Element {
        var id: UInt32
        var body: Range<Int>
    }

    var bytes: [UInt8]
    var position: Int
    var end: Int

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        position = 0
        end = bytes.count
    }

    init(_ parent: EBML, _ range: Range<Int>) {
        bytes = parent.bytes
        position = range.lowerBound
        end = min(range.upperBound, parent.bytes.count)
    }

    /// An element's id (with its length marker) and how many bytes it takes.
    static func id(_ b: [UInt8], _ at: Int, _ end: Int) -> (UInt32, Int)? {
        guard at < end, b[at] != 0 else { return nil }
        let length = b[at].leadingZeroBitCount + 1
        guard length <= 4, at + length <= end else { return nil }
        var value: UInt32 = 0
        for i in 0..<length { value = value << 8 | UInt32(b[at + i]) }
        return (value, length)
    }

    /// A variable-length number and how many bytes it takes; nil inside means "unknown size".
    static func number(_ b: [UInt8], _ at: Int, _ end: Int) -> (Int64?, Int)? {
        guard at < end, b[at] != 0 else { return nil }
        let length = b[at].leadingZeroBitCount + 1
        guard at + length <= end else { return nil }
        var value = UInt64(b[at]) & (0xFF >> UInt64(length))
        var ones = value == 0xFF >> UInt64(length)
        for i in 1..<max(length, 1) where length > 1 {
            value = value << 8 | UInt64(b[at + i])
            if b[at + i] != 0xFF { ones = false }
        }
        return (ones ? nil : Int64(value), length)
    }

    mutating func next() -> Element? {
        guard let (id, a) = Self.id(bytes, position, end), let (size, b) = Self.number(bytes, position + a, end) else { return nil }
        let start = position + a + b
        let stop = min(size.map { $0 > Int64(end - start) ? end : start + Int($0) } ?? end, end)
        position = stop
        return Element(id: id, body: start..<max(start, stop))
    }

    func children(_ element: Element) -> EBML { EBML(self, element.body) }

    func uint(_ e: Element) -> UInt64 { e.body.prefix(8).reduce(0) { $0 << 8 | UInt64(bytes[$1]) } }

    func float(_ e: Element) -> Double {
        switch e.body.count {
        case 4: Double(Float(bitPattern: UInt32(uint(e))))
        case 8: Double(bitPattern: uint(e))
        default: 0
        }
    }

    func string(_ e: Element) -> String {
        String(decoding: bytes[e.body].prefix { $0 != 0 }, as: UTF8.self)
    }

    func data(_ e: Element) -> [UInt8] { Array(bytes[e.body]) }
}

struct MKVTrack: Sendable {
    enum Kind: Sendable { case video, audio, subtitle, other }
    enum Packing: Sendable, Equatable { case none, stripped([UInt8]), zlib, other }

    var number: UInt64 = 0
    var kind = Kind.other
    var codec = ""
    var codecPrivate: [UInt8] = []
    var name: String?
    var language = "eng"
    var isDefault = true
    var isForced = false
    var isEnabled = true
    /// Nanoseconds a frame lasts, when the file says so.
    var frameDuration: Int64?
    var packing = Packing.none
    var isEncrypted = false

    var width = 0, height = 0
    /// Width by height as shown, when it differs from the stored size (DVDs).
    var display: (width: Int, height: Int)?
    /// ISO/IEC 23091-4 numbers: matrix, full range, transfer, primaries.
    var matrix: Int?, fullRange: Bool?, transfer: Int?, primaries: Int?
    /// The Dolby Vision profile.
    var dolbyVision: Int?

    var sampleRate = 8000.0
    var channels = 1
}

/// What the start of a Matroska file says about it.
struct MKVHeader: Sendable {
    struct Cue: Sendable, Equatable {
        /// Nanoseconds.
        var time: Int64
        /// Where the cluster starts in the file.
        var position: Int64
    }

    /// Nanoseconds per timestamp unit.
    var scale: Int64 = 1_000_000
    /// Nanoseconds.
    var duration: Int64?
    var tracks: [MKVTrack] = []
    var cues: [Cue] = []
    var firstCluster: Int64 = 0

    var video: MKVTrack? { tracks.first { $0.kind == .video && $0.isEnabled } ?? tracks.first { $0.kind == .video } }

    enum ID {
        static let ebml: UInt32 = 0x1A45DFA3, segment: UInt32 = 0x18538067, seekHead: UInt32 = 0x114D9B74
        static let info: UInt32 = 0x1549A966, tracks: UInt32 = 0x1654AE6B, cues: UInt32 = 0x1C53BB6B
        static let cluster: UInt32 = 0x1F43B675, tags: UInt32 = 0x1254C367, chapters: UInt32 = 0x1043A770
        static let attachments: UInt32 = 0x1941A469, void: UInt32 = 0xEC, crc: UInt32 = 0xBF
        static let topLevel: Set<UInt32> = [seekHead, info, tracks, cues, cluster, tags, chapters, attachments, void, crc]
    }

    static func read(_ source: CachedSource) async throws -> MKVHeader {
        var header = MKVHeader()
        var head = try await source.read(0..<65536)
        // Something stuck in front of the file is skipped.
        guard let start = find([0x1A, 0x45, 0xDF, 0xA3], in: head) else { throw MKVError.notMatroska }
        var position = Int64(start)
        guard let ebml = try await element(at: position, source), ebml.id == ID.ebml, let size = ebml.size else { throw MKVError.notMatroska }
        position = ebml.body + size
        while let next = try await element(at: position, source), next.id != ID.segment {
            guard let size = next.size else { throw MKVError.notMatroska }
            position = next.body + size
        }
        guard let segment = try await element(at: position, source) else { throw MKVError.notMatroska }
        let base = segment.body
        position = base
        head = []

        var wanted: [UInt32: Int64] = [:]
        var seen: Set<UInt32> = []
        func take(_ e: (id: UInt32, size: Int64?, body: Int64)) async throws {
            guard [ID.seekHead, ID.info, ID.tracks, ID.cues].contains(e.id), !seen.contains(e.id) || e.id == ID.seekHead else { return }
            let size = e.size ?? 0
            guard size < 64 << 20 else { throw MKVError.damaged("a header of \(size >> 20) MB") }
            let body = EBML(try await source.read(e.body..<e.body + size))
            guard e.id == ID.seekHead || e.id == ID.cues || Int64(body.bytes.count) == size else { return }
            seen.insert(e.id)
            switch e.id {
            case ID.seekHead: for (id, at) in seeks(body) where wanted[id] == nil && at < source.size { wanted[id] = base + at }
            case ID.info: header.readInfo(body)
            case ID.tracks: header.tracks = readTracks(body)
            default: header.rawCues(body, base: base)
            }
        }
        while let next = try await element(at: position, source) {
            if next.id == ID.cluster {
                header.firstCluster = position
                break
            }
            guard ID.topLevel.contains(next.id), let size = next.size else {
                // Nonsense between the headers: look for the next thing that makes sense.
                guard let found = try await nextCluster(after: position, source, limit: 16 << 20) else { throw MKVError.damaged("no video data") }
                position = found
                continue
            }
            try await take(next)
            position = next.body + size
        }
        // A file can keep its headers at the end and only point to them.
        for _ in 0..<2 {
            for (id, at) in wanted where !seen.contains(id) && at < source.size {
                if let e = try? await element(at: at, source), e.id == id { try? await take(e) }
            }
        }
        guard header.firstCluster > 0 else { throw MKVError.damaged("no video data") }
        guard !header.tracks.isEmpty else { throw MKVError.damaged("no track list") }
        // Times that would overflow are nonsense, and sort last, where they're dropped.
        header.cues = header.cues.map { Cue(time: time(UInt64($0.time), header.scale) ?? .max, position: $0.position) }
        return header
    }

    /// Nanoseconds; nil for times no film reaches (eleven days), which are damage.
    static func time(_ units: UInt64, _ scale: Int64) -> Int64? {
        let (time, tooBig) = Int64(clamping: units).multipliedReportingOverflow(by: scale)
        return tooBig || time > 1_000_000_000_000_000 ? nil : time
    }

    // MARK: Elements in the file

    static func element(at position: Int64, _ source: CachedSource) async throws -> (id: UInt32, size: Int64?, body: Int64)? {
        let b = try await source.read(position..<position + 12)
        guard let (id, a) = EBML.id(b, 0, b.count), let (size, c) = EBML.number(b, a, b.count) else { return nil }
        return (id, size, position + Int64(a + c))
    }

    static func find(_ pattern: [UInt8], in bytes: [UInt8], from: Int = 0) -> Int? {
        guard bytes.count >= pattern.count, from <= bytes.count - pattern.count else { return nil }
        return bytes.withUnsafeBufferPointer { b in
            var i = from
            let last = b.count - pattern.count
            outer: while i <= last {
                if b[i] != pattern[0] { i += 1; continue }
                for j in 1..<pattern.count where b[i + j] != pattern[j] { i += 1; continue outer }
                return i
            }
            return nil
        }
    }

    /// The next cluster that really is one: its id can also turn up by chance in the video.
    static func nextCluster(after position: Int64, _ source: CachedSource, limit: Int64) async throws -> Int64? {
        var at = position
        let window: Int64 = 1 << 20
        while at < min(source.size, position + limit) {
            // Past the cache: this much would push out what's in use.
            let bytes = try await source.source.read(at..<min(at + window + 64, source.size))
            guard bytes.count > 12 else { return nil }
            var from = 0
            while let hit = find([0x1F, 0x43, 0xB6, 0x75], in: bytes, from: from) {
                if hit >= Int(window) { break }
                if isCluster(bytes, hit) { return at + Int64(hit) }
                from = hit + 1
            }
            at += window
        }
        return nil
    }

    private static func isCluster(_ b: [UInt8], _ at: Int) -> Bool {
        guard let (_, length) = EBML.number(b, at + 4, b.count) else { return false }
        var reader = EBML(b)
        reader.position = at + 4 + length
        // The time comes first, after a checksum or padding at most.
        for _ in 0..<4 {
            guard let (id, _) = EBML.id(b, reader.position, b.count) else { return false }
            if id == 0xE7 { return true }
            guard [ID.crc, ID.void, 0xA7, 0xAB].contains(id), reader.next() != nil else { return false }
        }
        return false
    }

    // MARK: Parts of the header

    private static func seeks(_ body: EBML) -> [(UInt32, Int64)] {
        var body = body, out: [(UInt32, Int64)] = []
        while let seek = body.next() {
            guard seek.id == 0x4DBB else { continue }
            var inner = body.children(seek), id: UInt32 = 0, at: Int64?
            while let e = inner.next() {
                if e.id == 0x53AB { id = UInt32(truncatingIfNeeded: inner.uint(e)) }
                if e.id == 0x53AC { at = Int64(truncatingIfNeeded: inner.uint(e)) }
            }
            if let at, at >= 0, at < 1 << 56 { out.append((id, at)) }
        }
        return out
    }

    private mutating func readInfo(_ body: EBML) {
        var body = body, units: Double?
        while let e = body.next() {
            if e.id == 0x2AD7B1 { scale = Int64(clamping: body.uint(e)) }
            if e.id == 0x4489 { units = body.float(e) }
        }
        if scale <= 0 || scale > 1_000_000_000 { scale = 1_000_000 }
        if let units, units.isFinite, units > 0, units * Double(scale) < 1e15 { duration = Int64(units * Double(scale)) }
    }

    /// Times are left in the file's units: the scale may come later in the file.
    private mutating func rawCues(_ body: EBML, base: Int64) {
        var body = body
        var all: [(track: UInt64, cue: Cue)] = []
        while let point = body.next() {
            guard point.id == 0xBB else { continue }
            var inner = body.children(point), time: Int64?
            var places: [(UInt64, Int64)] = []
            while let e = inner.next() {
                if e.id == 0xB3 { time = Int64(clamping: inner.uint(e)) }
                guard e.id == 0xB7 else { continue }
                var place = inner.children(e), track: UInt64 = 0, at: Int64?
                while let p = place.next() {
                    if p.id == 0xF7 { track = place.uint(p) }
                    if p.id == 0xF1 { at = min(Int64(clamping: place.uint(p)), 1 << 56) }
                }
                if let at { places.append((track, at)) }
            }
            if let time { all += places.map { ($0.0, Cue(time: time, position: base + $0.1)) } }
        }
        cueTracks = all.map(\.track)
        cues = all.map(\.cue)
    }
    private(set) var cueTracks: [UInt64] = []

    /// The video's own index entries, in order, without the ones that make no sense.
    func videoCues(fileSize: Int64) -> [Cue] {
        guard let video else { return [] }
        let own = zip(cueTracks, cues).filter { $0.0 == video.number }.map(\.1).sorted { $0.time < $1.time }
        var out: [Cue] = []
        for cue in own where cue.position >= firstCluster && cue.position < fileSize && cue.time < .max {
            if let last = out.last, cue.time <= last.time || cue.position < last.position { continue }
            out.append(cue)
        }
        return out
    }

    private static func readTracks(_ body: EBML) -> [MKVTrack] {
        var body = body, out: [MKVTrack] = []
        while let entry = body.next() {
            guard entry.id == 0xAE else { continue }
            var e = body.children(entry), track = MKVTrack()
            while let x = e.next() {
                switch x.id {
                case 0xD7: track.number = e.uint(x)
                case 0x83: track.kind = switch e.uint(x) { case 1: .video; case 2: .audio; case 17: .subtitle; default: .other }
                case 0x86: track.codec = e.string(x)
                case 0x63A2: track.codecPrivate = e.data(x)
                case 0x536E: track.name = e.string(x)
                case 0x22B59C: if track.language == "eng" { track.language = e.string(x) }
                case 0x22B59D: track.language = e.string(x)
                case 0x88: track.isDefault = e.uint(x) != 0
                case 0x55AA: track.isForced = e.uint(x) != 0
                case 0xB9: track.isEnabled = e.uint(x) != 0
                case 0x23E383:
                    let value = e.uint(x)
                    if value > 0, value < 10_000_000_000 { track.frameDuration = Int64(value) }
                case 0xE0: readVideo(e.children(x), &track)
                case 0xE1: readAudio(e.children(x), &track)
                case 0x6D80: readEncodings(e.children(x), &track)
                case 0x41E4:
                    // Dolby Vision's settings: dvcC (profiles up to 7) or dvvC.
                    var m = e.children(x), type: UInt64 = 0, extra: [UInt8] = []
                    while let y = m.next() {
                        if y.id == 0x41E7 { type = m.uint(y) }
                        if y.id == 0x41ED { extra = m.data(y) }
                    }
                    if [0x64766343, 0x64767643].contains(type), extra.count > 2 { track.dolbyVision = Int(extra[2] >> 1) }
                default: break
                }
            }
            out.append(track)
        }
        return out
    }

    private static func readVideo(_ body: EBML, _ track: inout MKVTrack) {
        var body = body, width = 0, height = 0, unit: UInt64 = 0
        while let x = body.next() {
            switch x.id {
            case 0xB0: track.width = Int(min(body.uint(x), 65535))
            case 0xBA: track.height = Int(min(body.uint(x), 65535))
            case 0x54B0: width = Int(clamping: body.uint(x))
            case 0x54BA: height = Int(clamping: body.uint(x))
            case 0x54B2: unit = body.uint(x)
            case 0x55B0:
                var colour = body.children(x)
                while let y = colour.next() {
                    let value = Int(clamping: colour.uint(y))
                    switch y.id {
                    case 0x55B1: track.matrix = value
                    case 0x55B9: track.fullRange = value == 2
                    case 0x55BA: track.transfer = value
                    case 0x55BB: track.primaries = value
                    default: break
                    }
                }
            default: break
            }
        }
        // Unit 4 is "unknown"; the others are all a shape, whatever they're measured in.
        if width > 0, height > 0, width < 1 << 16, height < 1 << 16, unit != 4 { track.display = (width, height) }
    }

    private static func readAudio(_ body: EBML, _ track: inout MKVTrack) {
        var body = body
        while let x = body.next() {
            if x.id == 0xB5 { track.sampleRate = min(max(body.float(x), 0), 1_000_000) }
            if x.id == 0x9F { track.channels = Int(min(body.uint(x), 255)) }
        }
    }

    private static func readEncodings(_ body: EBML, _ track: inout MKVTrack) {
        var body = body, count = 0
        while let encoding = body.next() {
            guard encoding.id == 0x6240 else { continue }
            count += 1
            var inner = body.children(encoding), scope: UInt64 = 1, packing = MKVTrack.Packing.none
            while let x = inner.next() {
                switch x.id {
                case 0x5032: scope = inner.uint(x)
                case 0x5033: if inner.uint(x) == 1 { track.isEncrypted = true }
                case 0x5034:
                    var c = inner.children(x), algorithm: UInt64 = 0, settings: [UInt8] = []
                    while let y = c.next() {
                        if y.id == 0x4254 { algorithm = c.uint(y) }
                        if y.id == 0x4255 { settings = c.data(y) }
                    }
                    packing = algorithm == 0 ? .zlib : algorithm == 3 ? .stripped(settings) : .other
                default: break
                }
            }
            if scope & 1 == 1 { track.packing = count > 1 ? .other : packing }
        }
    }
}
