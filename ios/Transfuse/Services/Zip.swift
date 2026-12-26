import Foundation

/// Reads ZIP archives (EPUBs are ZIPs) with stored and deflated entries, in pure Swift so the
/// same code runs on iOS and in the Linux checks. No ZIP64 (books are far below 4 GB).
struct ZipArchive: Sendable {
    struct Entry: Hashable, Sendable {
        var path: String
        var method: UInt16
        var compressedSize: Int
        var size: Int
        var crc32: UInt32
        var headerOffset: Int
        var isDirectory: Bool { path.hasSuffix("/") }
    }

    enum Failure: LocalizedError, Equatable {
        case notAZip, unsupported(UInt16), corrupt(String)

        var errorDescription: String? {
            switch self {
            case .notAZip: "The file isn't a ZIP archive (EPUB)."
            case .unsupported(let method): "The book uses an unsupported compression (method \(method))."
            case .corrupt(let what): "The book file is damaged (\(what))."
            }
        }
    }

    let data: [UInt8]
    let entries: [Entry]

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        self.data = bytes
        entries = try Self.readCentralDirectory(bytes)
    }

    func entry(_ path: String) -> Entry? { entries.first { $0.path == path } }

    /// The uncompressed bytes of an entry, CRC-checked.
    func contents(of entry: Entry) throws -> [UInt8] {
        let o = entry.headerOffset
        guard o + 30 <= data.count, u32(o) == 0x04034b50 else { throw Failure.corrupt("local header") }
        let start = o + 30 + Int(u16(o + 26)) + Int(u16(o + 28))
        guard start + entry.compressedSize <= data.count else { throw Failure.corrupt("truncated entry") }
        let raw = Array(data[start..<start + entry.compressedSize])
        let out: [UInt8]
        switch entry.method {
        case 0: out = raw
        case 8: out = try Inflate.inflate(raw, expectedSize: entry.size)
        default: throw Failure.unsupported(entry.method)
        }
        guard out.count == entry.size, CRC32.checksum(out) == entry.crc32 else { throw Failure.corrupt(entry.path) }
        return out
    }

    func contents(of path: String) throws -> [UInt8] {
        guard let e = entry(path) else { throw Failure.corrupt("missing \(path)") }
        return try contents(of: e)
    }

    /// Writes every file into `directory` (paths stay inside it).
    func extract(to directory: URL) throws {
        let root = directory.standardizedFileURL
        for entry in entries where !entry.isDirectory {
            let target = root.appendingPathComponent(entry.path).standardizedFileURL
            guard target.path.hasPrefix(root.path + "/") else { continue } // "../" escapes
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(try contents(of: entry)).write(to: target, options: .atomic)
        }
    }

    private func u16(_ i: Int) -> UInt16 { UInt16(data[i]) | UInt16(data[i + 1]) << 8 }
    private func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }

    private static func readCentralDirectory(_ d: [UInt8]) throws -> [Entry] {
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard d.count >= 22 else { throw Failure.notAZip }
        // The end record is in the last 22 + 65535 (comment) bytes.
        var end = -1
        var i = d.count - 22
        while i >= max(0, d.count - 22 - 65535) {
            if d[i] == 0x50, d[i + 1] == 0x4b, d[i + 2] == 0x05, d[i + 3] == 0x06 { end = i; break }
            i -= 1
        }
        guard end >= 0 else { throw Failure.notAZip }
        let count = u16(end + 10)
        var p = u32(end + 16)
        var entries: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(p) == 0x02014b50 else { throw Failure.corrupt("central directory") }
            let nameLength = u16(p + 28), extra = u16(p + 30), comment = u16(p + 32)
            guard p + 46 + nameLength <= d.count else { throw Failure.corrupt("central directory") }
            let name = String(decoding: d[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            entries.append(Entry(path: name, method: UInt16(u16(p + 10)), compressedSize: u32(p + 20), size: u32(p + 24),
                                 crc32: UInt32(u32(p + 16)), headerOffset: u32(p + 42)))
            p += 46 + nameLength + extra + comment
        }
        return entries
    }
}

/// DEFLATE decoding (RFC 1951), after zlib's reference decoder puff.c.
enum Inflate {
    private struct Huffman {
        var count = [Int](repeating: 0, count: 16)
        var symbol: [Int]

        /// Canonical codes from code lengths.
        init(lengths: ArraySlice<Int>) {
            symbol = [Int](repeating: 0, count: lengths.count)
            for l in lengths { count[l] += 1 }
            var offsets = [Int](repeating: 0, count: 16)
            for len in 1..<15 { offsets[len + 1] = offsets[len] + count[len] }
            for (n, l) in lengths.enumerated() where l != 0 {
                symbol[offsets[l]] = n
                offsets[l] += 1
            }
        }
    }

    private struct Bits {
        let input: [UInt8]
        var position = 0
        var buffer = 0
        var available = 0

        mutating func bits(_ need: Int) throws -> Int {
            while available < need {
                guard position < input.count else { throw ZipArchive.Failure.corrupt("deflate stream ended early") }
                buffer |= Int(input[position]) << available
                position += 1
                available += 8
            }
            let value = buffer & ((1 << need) - 1)
            buffer >>= need
            available -= need
            return value
        }

        mutating func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1...15 {
                code |= try bits(1)
                let count = h.count[len]
                if code - count < first { return h.symbol[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw ZipArchive.Failure.corrupt("bad deflate code")
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                   4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let fixed: (Huffman, Huffman) = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { lengths[i] = 9 }
        for i in 256..<280 { lengths[i] = 7 }
        return (Huffman(lengths: lengths[...]), Huffman(lengths: [Int](repeating: 5, count: 30)[...]))
    }()

    static func inflate(_ input: [UInt8], expectedSize: Int = 0) throws -> [UInt8] {
        var s = Bits(input: input)
        var out: [UInt8] = []
        out.reserveCapacity(expectedSize)
        var last = 0
        repeat {
            last = try s.bits(1)
            switch try s.bits(2) {
            case 0: try stored(&s, &out)
            case 1: try codes(&s, &out, fixed.0, fixed.1)
            case 2:
                let (lengths, distances) = try dynamic(&s)
                try codes(&s, &out, lengths, distances)
            default: throw ZipArchive.Failure.corrupt("bad deflate block")
            }
        } while last == 0
        return out
    }

    private static func stored(_ s: inout Bits, _ out: inout [UInt8]) throws {
        s.buffer = 0
        s.available = 0 // to a byte boundary
        guard s.position + 4 <= s.input.count else { throw ZipArchive.Failure.corrupt("stored block") }
        let len = Int(s.input[s.position]) | Int(s.input[s.position + 1]) << 8
        let nlen = Int(s.input[s.position + 2]) | Int(s.input[s.position + 3]) << 8
        guard len == ~nlen & 0xffff else { throw ZipArchive.Failure.corrupt("stored block length") }
        s.position += 4
        guard s.position + len <= s.input.count else { throw ZipArchive.Failure.corrupt("stored block") }
        out.append(contentsOf: s.input[s.position..<s.position + len])
        s.position += len
    }

    private static func codes(_ s: inout Bits, _ out: inout [UInt8], _ lencode: Huffman, _ distcode: Huffman) throws {
        while true {
            var symbol = try s.decode(lencode)
            if symbol < 256 {
                out.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                symbol -= 257
                guard symbol < 29 else { throw ZipArchive.Failure.corrupt("bad length") }
                let length = lengthBase[symbol] + (try s.bits(lengthExtra[symbol]))
                let d = try s.decode(distcode)
                guard d < 30 else { throw ZipArchive.Failure.corrupt("bad distance") }
                let distance = distBase[d] + (try s.bits(distExtra[d]))
                guard distance <= out.count else { throw ZipArchive.Failure.corrupt("distance too far back") }
                let start = out.count - distance
                for i in 0..<length { out.append(out[start + i]) } // may overlap
            }
        }
    }

    private static func dynamic(_ s: inout Bits) throws -> (Huffman, Huffman) {
        let nlen = try s.bits(5) + 257, ndist = try s.bits(5) + 1, ncode = try s.bits(4) + 4
        guard nlen <= 286, ndist <= 30 else { throw ZipArchive.Failure.corrupt("bad code counts") }
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var lengths = [Int](repeating: 0, count: 320)
        for i in 0..<ncode { lengths[order[i]] = try s.bits(3) }
        let lencode = Huffman(lengths: lengths[0..<19])
        var index = 0
        while index < nlen + ndist {
            var symbol = try s.decode(lencode)
            if symbol < 16 {
                lengths[index] = symbol
                index += 1
            } else {
                var len = 0
                if symbol == 16 {
                    guard index > 0 else { throw ZipArchive.Failure.corrupt("repeat with no previous length") }
                    len = lengths[index - 1]
                    symbol = 3 + (try s.bits(2))
                } else if symbol == 17 {
                    symbol = 3 + (try s.bits(3))
                } else {
                    symbol = 11 + (try s.bits(7))
                }
                guard index + symbol <= nlen + ndist else { throw ZipArchive.Failure.corrupt("too many lengths") }
                for _ in 0..<symbol {
                    lengths[index] = len
                    index += 1
                }
            }
        }
        guard lengths[256] != 0 else { throw ZipArchive.Failure.corrupt("no end-of-block code") }
        return (Huffman(lengths: lengths[0..<nlen]), Huffman(lengths: lengths[nlen..<(nlen + ndist)]))
    }
}

/// CRC-32 (IEEE), for checking ZIP entries.
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xffffffff
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xffffffff
    }
}
