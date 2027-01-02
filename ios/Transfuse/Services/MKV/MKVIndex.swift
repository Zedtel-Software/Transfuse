import Foundation

/// Finds where a file can be started from: from its own index when that's right, else by looking.
struct MKVIndex: Sendable {
    var points: [MKVHeader.Cue]
    /// Nanoseconds: where the last piece ends.
    var end: Int64
    /// The file's own index was missing or wrong.
    var wasRebuilt: Bool

    /// `duration`: nanoseconds, as known from elsewhere, for files that don't say.
    static func find(_ source: CachedSource, _ header: MKVHeader, _ format: VideoFormat, duration: Int64?) async throws -> MKVIndex {
        guard let video = header.video else { throw MKVError.unsupported("a file without video") }
        // Only the start of each cluster matters here, so read little at a time.
        let small = CachedSource(source.source, size: source.size, piece: 8 << 10, capacity: 16 << 20)
        let scanner = Scanner(source: small, whole: source, header: header, video: video, format: format)
        var cues = header.videoCues(fileSize: source.size)
        // An index that goes on past the end of the file: the rest never arrived.
        let isCutOff = !cues.isEmpty && header.cues.contains { $0.position >= source.size }
        let known: Int64? = isCutOff ? nil : (header.duration ?? duration)
        let hasNone = cues.isEmpty
        // The index can start late; the file's first picture counts too.
        let first = try await scanner.firstKey(from: header.firstCluster)
        if let first, cues.first.map({ $0.time > first.time && $0.position > first.position }) ?? true { cues.insert(first, at: 0) }
        // Not a whole index: one that's missing, stops early, or has long holes.
        let sparse = zip(cues, cues.dropFirst()).contains { $1.time - $0.time > 40_000_000_000 }
        let short: Bool
        if let known { short = known - (cues.last?.time ?? 0) > 30_000_000_000 } else { short = cues.count < 2 }
        if !hasNone, !sparse, !short, try await scanner.agree(with: cues) {
            return MKVIndex(points: cues, end: try await scanner.end(after: cues.last!, known: known), wasRebuilt: false)
        }
        let found = try await scanner.scan()
        guard let last = found.last else { throw MKVError.noIndex }
        if zip(found, found.dropFirst()).contains(where: { $1.time - $0.time > 60_000_000_000 }) { throw MKVError.noIndex }
        // What the header claims doesn't count here: the file may have been cut off.
        return MKVIndex(points: found, end: try await scanner.end(after: last, known: nil), wasRebuilt: true)
    }

    private struct Scanner: Sendable {
        /// For reading a little in many places, and for reading on.
        var source: CachedSource
        var whole: CachedSource
        var header: MKVHeader
        var video: MKVTrack
        var format: VideoFormat

        func blocks(_ position: Int64) -> MKVBlocks { MKVBlocks(source, scale: header.scale, tracks: [video], from: position, most: 4096) }

        /// The first place from `position` on where the picture can start, as an index entry.
        func firstKey(from position: Int64) async throws -> MKVHeader.Cue? {
            var walk = blocks(position)
            for _ in 0..<2000 {
                guard let block = try await walk.next() else { return nil }
                if let frame = block.frames.first, format.startsHere(frame.data, marked: frame.isKey) {
                    return .init(time: frame.time, position: position)
                }
            }
            return nil
        }

        /// Looks at a few entries: each must lead to a cluster holding a picture to start from, at its time.
        func agree(with cues: [MKVHeader.Cue]) async throws -> Bool {
            let picks = Set([0, cues.count / 4, cues.count / 2, cues.count * 3 / 4, cues.count - 1])
            return try await withThrowingTaskGroup(of: Bool.self) { group in
                for index in picks {
                    let cue = cues[index]
                    group.addTask {
                        guard let e = try await MKVHeader.element(at: cue.position, source), e.id == MKVHeader.ID.cluster else { return false }
                        var walk = blocks(cue.position)
                        for _ in 0..<600 {
                            guard let block = try await walk.next(), walk.repairs == 0, let frame = block.frames.first else { return false }
                            if frame.time >= cue.time - 1_000_000, format.startsHere(frame.data, marked: frame.isKey) {
                                return abs(frame.time - cue.time) < 500_000_000
                            }
                        }
                        return false
                    }
                }
                for try await good in group where !good { return false }
                return true
            }
        }

        /// The end of the last piece: what the file says, unless its video goes on or stops elsewhere.
        func end(after last: MKVHeader.Cue, known: Int64?) async throws -> Int64 {
            if let known, known > last.time { return known }
            var walk = MKVBlocks(whole, scale: header.scale, tracks: [video], from: last.position), end = last.time
            while let block = try await walk.next() {
                for frame in block.frames { end = max(end, frame.time + (frame.duration ?? 40_000_000)) }
            }
            return max(end, last.time + 1_000_000)
        }

        /// Builds an index by going from cluster to cluster, from several places at once. Only the start
        /// of each cluster is read.
        func scan() async throws -> [MKVHeader.Cue] {
            let start = header.firstCluster, length = source.size - start
            let lanes = Int64(min(16, max(1, length >> 24)))
            let found = try await withThrowingTaskGroup(of: [MKVHeader.Cue].self) { group in
                for lane in 0..<lanes {
                    group.addTask { try await walk(from: start + length * lane / lanes, to: start + length * (lane + 1) / lanes) }
                }
                return try await group.reduce(into: []) { $0 += $1 }
            }
            var out: [MKVHeader.Cue] = []
            for cue in found.sorted(by: { $0.position < $1.position }) {
                if let last = out.last, cue.time <= last.time { continue }
                out.append(cue)
            }
            return out
        }

        private func walk(from: Int64, to: Int64) async throws -> [MKVHeader.Cue] {
            var out: [MKVHeader.Cue] = [], searched: Int64 = 0
            guard var position = try await MKVHeader.nextCluster(after: from, source, limit: to - from) else { return [] }
            while position < to {
                try Task.checkCancellation()
                let head = EBML(try await source.read(position..<position + 4096))
                guard let (id, a) = EBML.id(head.bytes, 0, head.bytes.count), id == MKVHeader.ID.cluster,
                      let (size, b) = EBML.number(head.bytes, a, head.bytes.count) else {
                    // Not where the last one said it would be.
                    guard let next = try await MKVHeader.nextCluster(after: position, source, limit: 64 << 20) else { return out }
                    searched += next - position
                    if searched > 512 << 20 { throw MKVError.noIndex }
                    position = next
                    continue
                }
                if let cue = try await key(inClusterAt: position, head) { out.append(cue) }
                if let size {
                    position += Int64(a + b) + size
                } else {
                    // A cluster of unknown length, as live recordings have: its end has to be searched for.
                    guard let next = try await MKVHeader.nextCluster(after: position + 4, source, limit: 64 << 20) else { return out }
                    searched += next - position
                    if searched > 512 << 20 { throw MKVError.noIndex }
                    position = next
                }
            }
            return out
        }

        /// The cluster's first video frame, if the picture can start there.
        private func key(inClusterAt position: Int64, _ head: EBML) async throws -> MKVHeader.Cue? {
            var walk = blocks(position)
            // Programs start a new cluster at a keyframe, so one further in would be found by chance only, at
            // the price of several more requests for each of a film's thousand clusters.
            guard let frame = try await walk.next()?.frames.first, format.startsHere(frame.data, marked: frame.isKey) else { return nil }
            return .init(time: frame.time, position: position)
        }
    }
}
