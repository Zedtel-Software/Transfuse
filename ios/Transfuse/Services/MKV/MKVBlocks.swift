import Foundation

/// One frame of video, one of sound, or one subtitle.
struct MKVFrame: Sendable {
    var track: UInt64
    /// Nanoseconds from the start of the file's own clock.
    var time: Int64
    var duration: Int64?
    var isKey: Bool
    var data: [UInt8]
}

/// Goes through a file's blocks in order from a cluster on. Damaged stretches are skipped to the next
/// cluster that reads right.
struct MKVBlocks: Sendable {
    struct Block: Sendable {
        var position: Int64
        var frames: [MKVFrame]
    }

    private let source: CachedSource
    private let scale: Int64
    private let tracks: [UInt64: MKVTrack]
    /// How much of each block to read, when only its start matters.
    private let most: Int64
    private(set) var position: Int64
    private var clusterTime: Int64?
    /// Where the current cluster ends, when it says.
    private var clusterEnd: Int64?
    /// Stretches that made no sense and were skipped.
    private(set) var repairs = 0

    /// `tracks`: the ones to read; other tracks' data isn't even downloaded when it stands apart.
    init(_ source: CachedSource, scale: Int64, tracks: [MKVTrack], from position: Int64, most: Int64 = .max) {
        self.source = source
        self.scale = scale
        self.tracks = Dictionary(tracks.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        self.position = position
        // Packed frames only make sense whole.
        self.most = tracks.allSatisfy { $0.packing != .zlib } ? most : .max
    }

    /// nil at the end of the file.
    mutating func next() async throws -> Block? {
        while position < source.size {
            try Task.checkCancellation()
            guard let e = try await MKVHeader.element(at: position, source), isKnown(e.id),
                  e.id == MKVHeader.ID.cluster || e.id == MKVHeader.ID.segment || fits(e) else {
                guard try await resync() else { return nil }
                continue
            }
            let at = position
            let end = e.size.map { e.body + $0 }
            switch e.id {
            case MKVHeader.ID.cluster:
                clusterTime = nil
                clusterEnd = end
                position = e.body
            case MKVHeader.ID.segment, MKVHeader.ID.ebml: // another file joined to this one, with its own clock
                position = source.size
            case 0xE7:
                let body = EBML(try await source.read(e.body..<end!))
                let units = body.bytes.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                clusterTime = MKVHeader.time(units, scale)
                position = end!
            case 0xA3, 0xA0:
                position = end!
                guard clusterTime != nil else { continue }
                if let frames = try await read(e.id, e.body..<end!), !frames.isEmpty { return Block(position: at, frames: frames) }
            default:
                position = end!
            }
        }
        return nil
    }

    private func isKnown(_ id: UInt32) -> Bool {
        // In a cluster: time, blocks, position, previous size, silent tracks, encrypted blocks.
        [0xE7, 0xA3, 0xA0, 0xA7, 0xAB, 0x5854, 0xAF].contains(id) || MKVHeader.ID.topLevel.contains(id) || id == MKVHeader.ID.segment
            || id == MKVHeader.ID.ebml
    }

    private func fits(_ e: (id: UInt32, size: Int64?, body: Int64)) -> Bool {
        guard let size = e.size else { return false }
        let end = e.body + size
        guard size <= 128 << 20 || e.id == MKVHeader.ID.attachments || e.id == MKVHeader.ID.void else { return false }
        // The last block of a download that stopped.
        guard end <= source.size else { return false }
        if [0xE7, 0xA3, 0xA0, 0xA7, 0xAB].contains(e.id), let clusterEnd, e.body <= clusterEnd, end > clusterEnd { return false }
        return true
    }

    private mutating func resync() async throws -> Bool {
        repairs += 1
        guard let found = try await MKVHeader.nextCluster(after: position + 1, source, limit: 64 << 20) else {
            position = source.size
            return false
        }
        position = found
        clusterEnd = nil
        return true
    }

    /// The frames of a SimpleBlock or BlockGroup; nil when they belong to a track nobody asked for.
    private func read(_ id: UInt32, _ whole: Range<Int64>) async throws -> [MKVFrame]? {
        let range = whole.lowerBound..<(Int64(whole.count) > most ? whole.lowerBound + most : whole.upperBound)
        if id == 0xA3 {
            let head = try await source.read(range.lowerBound..<min(range.lowerBound + 12, range.upperBound))
            guard case let (number?, _)? = EBML.number(head, 0, head.count), tracks[UInt64(number)] != nil else { return nil }
            let body = EBML(try await source.read(range))
            return frames(body.bytes, 0..<body.bytes.count, simple: true, duration: nil, isKey: false)
        }
        // A group starts with its block, as good as always: see whose it is before reading all of it.
        let head = try await source.read(range.lowerBound..<min(range.lowerBound + 24, range.upperBound))
        if let (inner, a) = EBML.id(head, 0, head.count), inner == 0xA1, let (_, b) = EBML.number(head, a, head.count),
           case let (number?, _)? = EBML.number(head, a + b, head.count), tracks[UInt64(number)] == nil { return nil }
        var group = EBML(try await source.read(range)), block: Range<Int>?, duration: Int64?, refers = false
        while let e = group.next() {
            switch e.id {
            case 0xA1: block = e.body
            case 0x9B: duration = MKVHeader.time(group.uint(e), scale)
            case 0xFB: refers = true
            default: break
            }
        }
        guard let block else { return nil }
        return frames(group.bytes, block, simple: false, duration: duration, isKey: !refers)
    }

    private func frames(_ b: [UInt8], _ range: Range<Int>, simple: Bool, duration: Int64?, isKey: Bool) -> [MKVFrame]? {
        guard case let (number?, length)? = EBML.number(b, range.lowerBound, range.upperBound), let track = tracks[UInt64(number)],
              let clusterTime, range.lowerBound + length + 3 <= range.upperBound else { return nil }
        var at = range.lowerBound + length
        let relative = Int16(bitPattern: UInt16(b[at]) << 8 | UInt16(b[at + 1]))
        let flags = b[at + 2]
        at += 3
        let time = clusterTime + Int64(relative) * scale
        guard let sizes = Self.lacing(Int(flags >> 1 & 3), b, &at, range.upperBound) else { return nil }
        let each: Int64? = track.frameDuration ?? duration.map { $0 / Int64(max(sizes.count, 1)) }
        var out: [MKVFrame] = []
        for (index, size) in sizes.enumerated() {
            guard size >= 0, at + size <= range.upperBound else { break }
            var data = Array(b[at..<at + size])
            at += size
            switch track.packing {
            case .none: break
            case .stripped(let start): data = start + data
            case .zlib:
                // Two bytes of zlib header, then plain deflate.
                guard data.count > 6, let plain = try? Inflate.inflate(Array(data[2...]), expectedSize: data.count * 4) else { continue }
                data = plain
            case .other: continue
            }
            guard !data.isEmpty else { continue }
            out.append(MKVFrame(track: track.number, time: time + Int64(index) * (each ?? 0), duration: duration ?? track.frameDuration,
                                isKey: simple ? flags & 0x80 != 0 : isKey, data: data))
        }
        return out
    }

    /// The size of each frame packed into a block.
    private static func lacing(_ kind: Int, _ b: [UInt8], _ at: inout Int, _ end: Int) -> [Int]? {
        guard kind != 0 else { return [end - at] }
        guard at < end else { return nil }
        let count = Int(b[at]) + 1
        at += 1
        var sizes: [Int] = []
        switch kind {
        case 1: // Xiph
            for _ in 0..<count - 1 {
                var size = 0
                while true {
                    guard at < end else { return nil }
                    size += Int(b[at])
                    at += 1
                    if b[at - 1] != 255 { break }
                }
                sizes.append(size)
            }
        case 3: // EBML: the first size, then differences
            guard count > 1 else { break }
            guard case let (first?, length)? = EBML.number(b, at, end), first < 1 << 30 else { return nil }
            at += length
            sizes.append(Int(first))
            for _ in 1..<max(count - 1, 1) where count > 2 {
                guard let (raw, length) = EBML.number(b, at, end) else { return nil }
                at += length
                let bits = 7 * length
                let value = raw ?? (Int64(1) << Int64(bits)) - 1
                let size = Int64(sizes.last!) + value - ((Int64(1) << Int64(bits - 1)) - 1)
                guard size >= 0, size < 1 << 30 else { return nil }
                sizes.append(Int(size))
            }
        default: // all the same size
            return Array(repeating: (end - at) / count, count: count)
        }
        let rest = end - at - sizes.reduce(0, +)
        guard rest >= 0 else { return nil }
        return sizes + [rest]
    }
}
