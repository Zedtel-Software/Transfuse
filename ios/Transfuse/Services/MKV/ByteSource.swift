import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Somewhere bytes can be read from at any offset: a file on a server, or on this device.
protocol ByteSource: Sendable {
    func size() async throws -> Int64
    /// The bytes of `range`, fewer when it runs past the end.
    func read(_ range: Range<Int64>) async throws -> [UInt8]
}

enum MKVError: LocalizedError, Equatable {
    case notMatroska
    /// The file is fine, but Apple's player can't play what's in it.
    case unsupported(String)
    /// Nothing says where the keyframes are, and looking for them would take too long.
    case noIndex
    case damaged(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notMatroska: "This isn't an MKV file."
        case .unsupported(let what): "Can't be played on this device as it is: \(what)."
        case .noIndex: "This file has no index to skip around with."
        case .damaged(let what): "The file is damaged (\(what))."
        case .network(let what): "Couldn't read the file: \(what)."
        }
    }
}

struct FileSource: ByteSource {
    var url: URL

    func size() async throws -> Int64 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return Int64(try handle.seekToEnd())
    }

    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        guard !range.isEmpty else { return [] }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        return [UInt8](try handle.read(upToCount: range.count) ?? Data())
    }
}

/// A file on a server that answers Range requests.
struct HTTPSource: ByteSource {
    var url: URL
    var session: URLSession = Self.many

    /// Finding the keyframes of a file without an index takes many small reads at once.
    private static let many: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 16
        return URLSession(configuration: configuration)
    }()

    func size() async throws -> Int64 {
        let (_, response) = try await get(0..<1)
        guard let range = response.value(forHTTPHeaderField: "Content-Range"),
              let total = range.split(separator: "/").last.flatMap({ Int64($0) }) else {
            throw MKVError.network("the server didn't say how big it is")
        }
        return total
    }

    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        guard !range.isEmpty else { return [] }
        return try await [UInt8](get(range).0)
    }

    private func get(_ range: Range<Int64>) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MKVError.network("no answer") }
        // A plain 200 would be the whole film.
        guard http.statusCode == 206 else { throw MKVError.network("status \(http.statusCode)") }
        return (data, http)
    }
}

/// Keeps what was read, in pieces, so that the picture, each sound track and the subtitles of the same
/// few seconds are downloaded once.
actor CachedSource {
    /// The most asked for in one request, so a skip doesn't wait behind a long download.
    private static let longest: Int64 = 4 << 20

    nonisolated let source: any ByteSource
    nonisolated let size: Int64
    private nonisolated let piece: Int64
    private let capacity: Int
    private var pieces: [Int64: [UInt8]] = [:]
    private var lastUse: [Int64: Int] = [:]
    private var clock = 0
    private var held = 0
    private var loading: [Int64: Task<[UInt8], Error>] = [:]

    init(_ source: any ByteSource, size: Int64, piece: Int64 = 256 << 10, capacity: Int = 128 << 20) {
        self.source = source
        self.size = size
        self.piece = piece
        self.capacity = capacity
    }

    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        let lower = max(0, range.lowerBound), upper = min(range.upperBound, size)
        guard lower < upper else { return [] }
        let range = lower..<upper
        let first = range.lowerBound / piece, last = (range.upperBound - 1) / piece
        var out: [UInt8] = []
        out.reserveCapacity(range.count)
        for index in first...last {
            let bytes = try await piece(index, upTo: last)
            let start = index * piece
            let from = Int(max(range.lowerBound - start, 0)), to = Int(min(range.upperBound - start, Int64(bytes.count)))
            // A server that sends less than it has: what's there is all there is.
            guard from < to else { break }
            out.append(contentsOf: bytes[from..<to])
        }
        return out
    }

    /// Starts loading `range` without waiting for it.
    func prefetch(_ range: Range<Int64>) {
        let upper = min(range.upperBound, size)
        guard range.lowerBound < upper else { return }
        let last = (upper - 1) / piece
        var index = range.lowerBound / piece
        while index <= last { index = load(index, upTo: last) }
    }

    private func piece(_ index: Int64, upTo last: Int64) async throws -> [UInt8] {
        clock += 1
        lastUse[index] = clock
        if let known = pieces[index] { return known }
        if loading[index] == nil { _ = load(index, upTo: last) }
        guard let task = loading[index] else { return pieces[index] ?? [] }
        do {
            return try await task.value
        } catch {
            loading[index] = nil
            throw error
        }
    }

    /// Requests the missing pieces from `index` on as one download. Returns the next piece to look at.
    private func load(_ index: Int64, upTo last: Int64) -> Int64 {
        guard pieces[index] == nil, loading[index] == nil else { return index + 1 }
        var end = index + 1
        while end <= last, (end - index) * piece < Self.longest, pieces[end] == nil, loading[end] == nil { end += 1 }
        let source = source, piece = piece
        let bytes = index * piece..<min(end * piece, size)
        let run = Task { try await source.read(bytes) }
        for one in index..<end {
            loading[one] = Task {
                let all = try await run.value
                let from = min(Int((one - index) * piece), all.count), to = min(from + Int(piece), all.count)
                let part = Array(all[from..<to])
                self.keep(one, part)
                return part
            }
        }
        return end
    }

    private func keep(_ index: Int64, _ bytes: [UInt8]) {
        loading[index] = nil
        if pieces[index] == nil { held += bytes.count }
        pieces[index] = bytes
        clock += 1
        lastUse[index] = max(lastUse[index] ?? 0, clock)
        guard held > capacity else { return }
        // Make room for a while, so this isn't done for every piece.
        for oldest in pieces.keys.sorted(by: { lastUse[$0] ?? 0 < lastUse[$1] ?? 0 }) where oldest != index {
            held -= pieces.removeValue(forKey: oldest)?.count ?? 0
            lastUse[oldest] = nil
            if held <= capacity * 3 / 4 { break }
        }
    }
}
