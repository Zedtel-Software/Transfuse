import Foundation

/// Reads video and sound settings bit by bit.
struct BitReader {
    private let bytes: [UInt8]
    private(set) var position = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var isPastEnd: Bool { position > bytes.count * 8 }

    mutating func bits(_ count: Int) -> Int {
        var value = 0
        for _ in 0..<count {
            let byte = position >> 3
            value = value << 1 | (byte < bytes.count ? Int(bytes[byte] >> UInt8(7 - position & 7)) & 1 : 0)
            position += 1
        }
        return value
    }

    mutating func flag() -> Bool { bits(1) == 1 }

    /// Exp-Golomb.
    mutating func golomb() -> Int {
        var zeros = 0
        while bits(1) == 0 {
            zeros += 1
            if zeros > 31 || isPastEnd { return 0 }
        }
        return (1 << zeros) - 1 + bits(zeros)
    }
}

/// How a video track's frames are stored, and what an MP4 needs to say about them.
struct VideoFormat: Sendable {
    enum Codec: Sendable { case h264, hevc }

    var codec: Codec
    /// The avcC or hvcC box's contents.
    var configuration: [UInt8]
    /// Frames come with start codes instead of lengths, as in a broadcast.
    var hasStartCodes: Bool
    /// How many bytes each length takes.
    var lengthSize: Int
    /// For the playlist's CODECS.
    var name: String

    init(_ track: MKVTrack, firstKey: [UInt8]?) throws {
        if track.isEncrypted { throw MKVError.unsupported("an encrypted video") }
        switch track.codec {
        case "V_MPEG4/ISO/AVC": codec = .h264
        case "V_MPEGH/ISO/HEVC": codec = .hevc
        default: throw MKVError.unsupported(track.codec)
        }
        // Without its own processing, profile 5 comes out green and purple.
        if track.dolbyVision == 5 { throw MKVError.unsupported("Dolby Vision profile 5") }

        let given = track.codecPrivate
        let codec = codec
        hasStartCodes = given.first != 1 && (given.isEmpty || given.starts(with: [0, 0, 0, 1]) || given.starts(with: [0, 0, 1]))
        if hasStartCodes {
            lengthSize = 4
            guard codec == .h264 else { throw MKVError.unsupported("HEVC without its settings") }
            let units = Self.startCodeUnits(given + [0, 0, 1] + (firstKey ?? []))
            guard let sps = units.first(where: { $0.first.map { $0 & 31 } == 7 }), sps.count > 4,
                  let pps = units.first(where: { $0.first.map { $0 & 31 } == 8 }) else {
                throw MKVError.unsupported("H.264 without its settings")
            }
            configuration = [1, sps[1], sps[2], sps[3], 0xFF, 0xE1] + Self.sized(sps) + [1] + Self.sized(pps)
        } else if codec == .h264 {
            guard given.count > 6 else { throw MKVError.damaged("H.264 settings") }
            configuration = given
            lengthSize = Int(given[4] & 3) + 1
        } else {
            guard given.count >= 23 else { throw MKVError.damaged("HEVC settings") }
            lengthSize = Int(given[21] & 3) + 1
            configuration = given
            // Settings kept only in the video itself.
            if given[22] == 0 {
                let units = Self.lengthUnits(firstKey ?? [], lengthSize)
                var arrays: [UInt8] = [], count: UInt8 = 0
                for type: UInt8 in [32, 33, 34] {
                    guard let unit = units.first(where: { $0.first.map { $0 >> 1 & 63 } == type }) else {
                        throw MKVError.unsupported("HEVC without its settings")
                    }
                    arrays += [0x80 | type, 0, 1] + Self.sized(unit)
                    count += 1
                }
                configuration = Array(given[..<22]) + [count] + arrays
            }
        }

        let c = configuration
        switch codec {
        case .h264:
            // 10-bit, 4:2:2 and 4:4:4 H.264 can't be decoded by any iPhone or iPad.
            if [110, 122, 244, 44].contains(c[1]) { throw MKVError.unsupported("10-bit H.264") }
            name = "avc1." + [c[1], c[2], c[3]].map { String(format: "%02X", $0) }.joined()
        case .hevc:
            let chroma = c[16] & 3, depth = max(c[17] & 7, c[18] & 7)
            if chroma != 1 || depth > 2 { throw MKVError.unsupported("this kind of HEVC") }
            let space = ["", "A", "B", "C"][Int(c[1] >> 6)]
            let compatible = c[2...5].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            var reversed: UInt32 = 0
            for bit in 0..<32 where compatible >> UInt32(bit) & 1 == 1 { reversed |= 1 << UInt32(31 - bit) }
            var constraints = Array(c[6...11])
            while constraints.count > 1, constraints.last == 0 { constraints.removeLast() }
            name = "hvc1.\(space)\(c[1] & 31).\(String(reversed, radix: 16, uppercase: true)).\(c[1] & 32 == 0 ? "L" : "H")\(c[12])."
                + constraints.map { String($0, radix: 16, uppercase: true) }.joined(separator: ".")
        }
    }

    /// A frame as an MP4 stores it: every unit after its length.
    func packed(_ data: [UInt8]) -> [UInt8] {
        guard hasStartCodes else { return data }
        var out: [UInt8] = []
        out.reserveCapacity(data.count + 16)
        for unit in Self.startCodeUnits(data) where !unit.isEmpty {
            let n = UInt32(unit.count)
            out += [UInt8(n >> 24), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]
            out += unit
        }
        return out
    }

    /// Whether the picture can start here. The file's own mark is checked against the frame, as some
    /// programs mark every frame or none.
    func startsHere(_ data: [UInt8], marked: Bool) -> Bool {
        var recovery = false, whole = false
        forEachUnit(data) { first, second, third in
            switch codec {
            case .h264:
                let type = first & 31
                if type == 5 { whole = true }
                if type == 6, second == 6 { recovery = true }
                // The slice's kind sits right behind its start, both in a few bits.
                if type == 1, marked {
                    var reader = BitReader([second, third])
                    _ = reader.golomb()
                    if [2, 4, 7, 9].contains(reader.golomb()) { recovery = true }
                }
                return type == 1 || type == 5
            case .hevc:
                let type = first >> 1 & 63
                if (16...23).contains(type) { whole = true }
                return type < 32
            }
        }
        return whole || (recovery && marked)
    }

    /// Calls `body` with each unit's first three bytes until it returns true.
    private func forEachUnit(_ data: [UInt8], _ body: (UInt8, UInt8, UInt8) -> Bool) {
        if hasStartCodes {
            for unit in Self.startCodeUnits(data) where unit.count > 2 {
                if body(unit[0], unit[1], unit[2]) { return }
            }
            return
        }
        var at = 0
        while at + lengthSize + 3 <= data.count {
            let size = data[at..<at + lengthSize].reduce(0) { $0 << 8 | Int($1) }
            guard size > 0 else { return }
            let start = at + lengthSize
            if body(data[start], data[start + 1], data[start + 2]) { return }
            at = start + size
        }
    }

    static func sized(_ unit: [UInt8]) -> [UInt8] { [UInt8(unit.count >> 8 & 255), UInt8(unit.count & 255)] + unit }

    static func lengthUnits(_ data: [UInt8], _ lengthSize: Int) -> [[UInt8]] {
        var out: [[UInt8]] = [], at = 0
        while at + lengthSize <= data.count {
            let size = data[at..<at + lengthSize].reduce(0) { $0 << 8 | Int($1) }
            at += lengthSize
            guard size > 0, at + size <= data.count else { break }
            out.append(Array(data[at..<at + size]))
            at += size
        }
        return out
    }

    static func startCodeUnits(_ data: [UInt8]) -> [[UInt8]] {
        var out: [[UInt8]] = [], start: Int?, i = 0
        func close(_ end: Int) {
            guard let start, start < end else { return }
            var end = end
            while end > start, data[end - 1] == 0 { end -= 1 }
            if end > start { out.append(Array(data[start..<end])) }
        }
        while i + 2 < data.count {
            if data[i + 2] > 1 { i += 3 } else if data[i] == 0, data[i + 1] == 0, data[i + 2] == 1 {
                close(i)
                start = i + 3
                i += 3
            } else { i += 1 }
        }
        close(data.count)
        return out
    }
}

/// The same for a sound track.
struct AudioFormat: Sendable {
    enum Codec: Sendable { case aac, ac3, eac3, flac }

    var codec: Codec
    var name: String
    var rate: Int
    var channels: Int
    /// Samples in each frame.
    var samples: Int
    /// The box that describes the sound (esds, dac3, dec3 or dfLa), with its name.
    var box: (type: String, body: [UInt8])
    /// Each AAC frame carries a header of its own, which an MP4 doesn't want.
    var hasADTS = false

    init(_ track: MKVTrack, first: [UInt8]) throws {
        if track.isEncrypted { throw MKVError.unsupported("encrypted sound") }
        channels = track.channels
        switch track.codec {
        case let c where c.hasPrefix("A_AAC"):
            codec = .aac
            var settings = track.codecPrivate
            hasADTS = first.count > 7 && first[0] == 0xFF && first[1] & 0xF6 == 0xF0
            if settings.count < 2 {
                if hasADTS {
                    let object = Int(first[2] >> 6) + 1, frequency = Int(first[2] >> 2 & 15)
                    let layout = Int(first[2] & 1) << 2 | Int(first[3] >> 6)
                    settings = Self.aacSettings(object, frequency, layout)
                } else {
                    let frequency = Self.aacRates.firstIndex(of: Int(track.sampleRate)) ?? 3
                    settings = Self.aacSettings(2, frequency, track.channels == 8 ? 7 : track.channels)
                }
            }
            var reader = BitReader(settings)
            var object = reader.bits(5)
            if object == 31 { object = 32 + reader.bits(6) }
            let frequency = reader.bits(4)
            rate = frequency == 15 ? reader.bits(24) : frequency < Self.aacRates.count ? Self.aacRates[frequency] : 0
            let layout = reader.bits(4)
            if layout > 0 { channels = layout == 7 ? 8 : layout }
            samples = 1024
            name = "mp4a.40.\(object)"
            box = ("esds", Self.esds(settings))
            guard rate > 0, [2, 5, 29].contains(object) else { throw MKVError.unsupported("this kind of AAC") }
        case "A_AC3", "A_AC3/BSID9", "A_AC3/BSID10":
            guard let info = AC3.read(first), !info.isEnhanced else { throw MKVError.damaged("Dolby Digital sound") }
            codec = .ac3
            name = "ac-3"
            (rate, channels, samples) = (info.rate, info.channels, 1536)
            let bits = info.code << 22 | info.bsid << 17 | info.mode << 14 | info.layout << 11 | (info.lfe ? 1 : 0) << 10 | info.rateCode << 5
            box = ("dac3", [UInt8(bits >> 16 & 255), UInt8(bits >> 8 & 255), UInt8(bits & 255)])
        case "A_EAC3":
            guard let info = AC3.read(first) else { throw MKVError.damaged("Dolby Digital Plus sound") }
            codec = .eac3
            name = "ec-3"
            (rate, channels, samples) = (info.rate, info.channels, info.samples)
            let frames = AC3.frames(first)
            let dependent = frames.filter(\.isDependent).count
            let kbps = frames.reduce(0) { $0 + $1.size } * 8 * info.rate / max(info.samples, 1) / 1000
            var writer = BitWriter()
            writer.put(kbps, 13); writer.put(0, 3)
            writer.put(info.code, 2); writer.put(info.bsid, 5); writer.put(0, 1); writer.put(0, 1); writer.put(info.mode, 3)
            writer.put(info.layout, 3); writer.put(info.lfe ? 1 : 0, 1); writer.put(0, 3); writer.put(dependent, 4)
            // Left and right surround back: what a dependent part holds in practice.
            if dependent > 0 { writer.put(1 << 1, 9); channels = 8 } else { writer.put(0, 1) }
            box = ("dec3", writer.bytes)
        case "A_FLAC":
            codec = .flac
            name = "fLaC"
            var settings = track.codecPrivate
            if settings.starts(with: Array("fLaC".utf8)) { settings.removeFirst(4) }
            guard settings.count >= 38, settings[0] & 127 == 0 else { throw MKVError.damaged("FLAC settings") }
            settings = [0x80] + settings[1..<38]
            samples = Int(settings[4]) << 8 | Int(settings[5])
            rate = Int(settings[14]) << 12 | Int(settings[15]) << 4 | Int(settings[16]) >> 4
            channels = Int(settings[16] >> 1 & 7) + 1
            box = ("dfLa", [0, 0, 0, 0] + settings)
            guard rate > 0, rate <= 48000, samples > 0 else { throw MKVError.unsupported("this kind of FLAC") }
        default:
            throw MKVError.unsupported(track.codec)
        }
        guard rate > 0, channels > 0 else { throw MKVError.damaged("sound settings") }
    }

    func packed(_ data: [UInt8]) -> [UInt8] {
        guard hasADTS, data.count > 9, data[0] == 0xFF, data[1] & 0xF6 == 0xF0 else { return data }
        return Array(data[(data[1] & 1 == 1 ? 7 : 9)...])
    }

    private static let aacRates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    private static func aacSettings(_ object: Int, _ frequency: Int, _ layout: Int) -> [UInt8] {
        let bits = object << 11 | frequency << 7 | layout << 3
        return [UInt8(bits >> 8 & 255), UInt8(bits & 255)]
    }

    private static func esds(_ settings: [UInt8]) -> [UInt8] {
        func part(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
            let n = body.count
            return [tag, 0x80 | UInt8(n >> 21 & 127), 0x80 | UInt8(n >> 14 & 127), 0x80 | UInt8(n >> 7 & 127), UInt8(n & 127)] + body
        }
        let decoder = [0x40, 0x15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] + part(5, settings)
        return [0, 0, 0, 0] + part(3, [0, 1, 0] + part(4, decoder) + part(6, [2]))
    }
}

struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private var used = 0

    mutating func put(_ value: Int, _ count: Int) {
        for bit in stride(from: count - 1, through: 0, by: -1) {
            if used & 7 == 0 { bytes.append(0) }
            if value >> bit & 1 == 1 { bytes[bytes.count - 1] |= 1 << UInt8(7 - used & 7) }
            used += 1
        }
    }
}

/// The start of a Dolby Digital (Plus) frame.
struct AC3 {
    var isEnhanced: Bool
    var isDependent = false
    var size: Int
    var code: Int, bsid: Int, mode: Int, layout: Int, lfe: Bool, rateCode: Int
    var rate: Int
    var samples: Int

    var channels: Int { [2, 1, 2, 3, 3, 4, 4, 5][layout] + (lfe ? 1 : 0) }

    private static let rates = [48000, 44100, 32000]
    private static let kbps = [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576, 640]

    static func read(_ b: [UInt8], at: Int = 0) -> AC3? {
        guard at + 8 <= b.count, b[at] == 0x0B, b[at + 1] == 0x77 else { return nil }
        let bsid = Int(b[at + 5] >> 3)
        var r = BitReader(Array(b[at + 2..<min(at + 16, b.count)]))
        if bsid > 10 {
            let kind = r.bits(2)
            _ = r.bits(3)
            let size = (r.bits(11) + 1) * 2
            let code = r.bits(2), second = r.bits(2)
            let rate = code == 3 ? rates[min(second, 2)] / 2 : rates[code]
            let blocks = code == 3 ? 6 : [1, 2, 3, 6][second]
            let layout = r.bits(3), lfe = r.flag()
            return AC3(isEnhanced: true, isDependent: kind == 1, size: size, code: code, bsid: bsid, mode: 0, layout: layout, lfe: lfe,
                       rateCode: 0, rate: rate, samples: blocks * 256)
        }
        _ = r.bits(16)
        let code = r.bits(2), sizeCode = r.bits(6)
        guard code < 3, sizeCode >> 1 < kbps.count else { return nil }
        _ = r.bits(5)
        let mode = r.bits(3), layout = r.bits(3)
        if layout & 1 == 1, layout != 1 { _ = r.bits(2) }
        if layout & 4 != 0 { _ = r.bits(2) }
        if layout == 2 { _ = r.bits(2) }
        let lfe = r.flag()
        let words = kbps[sizeCode >> 1] * 1536 * 1000 / rates[code] / 16 + (code == 1 ? sizeCode & 1 : 0)
        return AC3(isEnhanced: false, size: words * 2, code: code, bsid: bsid, mode: mode, layout: layout, lfe: lfe, rateCode: sizeCode >> 1,
                   rate: rates[code], samples: 1536)
    }

    /// Every frame packed into `b`.
    static func frames(_ b: [UInt8]) -> [AC3] {
        var out: [AC3] = [], at = 0
        while let frame = read(b, at: at), frame.size > 0 {
            out.append(frame)
            at += frame.size
        }
        return out
    }
}
