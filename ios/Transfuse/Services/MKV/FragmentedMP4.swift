import Foundation

/// Writes the pieces of a fragmented MP4, which is what Apple's player takes over HLS.
enum FragmentedMP4 {
    struct Sample {
        var data: [UInt8]
        /// In the track's own units.
        var duration: Int
        /// How much later than its turn it's shown; can be negative.
        var offset: Int = 0
        var isKey = true
    }

    static func box(_ type: String, _ body: [UInt8]...) -> [UInt8] {
        let size = body.reduce(8) { $0 + $1.count }
        var out: [UInt8] = []
        out.reserveCapacity(size)
        out += u32(size) + Array(type.utf8)
        for part in body { out += part }
        return out
    }

    static func u16(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)] }
    static func u32(_ v: Int) -> [UInt8] { u16(v >> 16) + u16(v) }
    static func u64(_ v: Int) -> [UInt8] { u32(v >> 32) + u32(v) }
    private static func zeros(_ n: Int) -> [UInt8] { [UInt8](repeating: 0, count: n) }

    static func videoHeader(_ track: MKVTrack, _ format: VideoFormat, timescale: Int) -> [UInt8] {
        var extras = box(format.codec == .h264 ? "avcC" : "hvcC", format.configuration)
        if let display = track.display, track.width > 0, track.height > 0 {
            // Pixels that aren't square, as on a DVD.
            var h = display.width * track.height, v = display.height * track.width
            var (a, b) = (h, v)
            while b != 0 { (a, b) = (b, a % b) }
            (h, v) = (h / max(a, 1), v / max(a, 1))
            // A pixel's worth of rounding isn't a shape.
            if h != v, abs(Double(h) / Double(v) - 1) > 0.004 { extras += box("pasp", u32(h), u32(v)) }
        }
        if track.primaries != nil || track.transfer != nil || track.matrix != nil {
            extras += box("colr", Array("nclx".utf8), u16(track.primaries ?? 2), u16(track.transfer ?? 2), u16(track.matrix ?? 2),
                          [track.fullRange == true ? 0x80 : 0])
        }
        let entry = box(format.codec == .h264 ? "avc1" : "hvc1", zeros(6), u16(1), zeros(16), u16(track.width), u16(track.height),
                        u32(0x480000), u32(0x480000), zeros(4), u16(1), zeros(32), u16(24), u16(0xFFFF), extras)
        return header(entry, handler: "vide", media: box("vmhd", [0, 0, 0, 1], zeros(8)), timescale: timescale,
                      width: track.width, height: track.height)
    }

    static func audioHeader(_ format: AudioFormat) -> [UInt8] {
        let type = switch format.codec { case .aac: "mp4a"; case .ac3: "ac-3"; case .eac3: "ec-3"; case .flac: "fLaC" }
        let entry = box(type, zeros(6), u16(1), zeros(8), u16(format.channels), u16(16), zeros(4), u16(min(format.rate, 65535)), zeros(2),
                        box(format.box.type, format.box.body))
        return header(entry, handler: "soun", media: box("smhd", zeros(8)), timescale: format.rate, width: 0, height: 0)
    }

    private static func header(_ entry: [UInt8], handler: String, media: [UInt8], timescale: Int, width: Int, height: Int) -> [UInt8] {
        let matrix = u32(0x10000) + zeros(12) + u32(0x10000) + zeros(12) + u32(0x40000000)
        let table = box("stbl", box("stsd", zeros(4), u32(1), entry), box("stts", zeros(8)), box("stsc", zeros(8)),
                        box("stsz", zeros(12)), box("stco", zeros(8)))
        let information = box("minf", media, box("dinf", box("dref", zeros(4), u32(1), box("url ", [0, 0, 0, 1]))), table)
        let media = box("mdia", box("mdhd", zeros(12), u32(timescale), zeros(4), [0x55, 0xC4], zeros(2)),
                        box("hdlr", zeros(8), Array(handler.utf8), zeros(12), [0]), information)
        let track = box("trak", box("tkhd", [0, 0, 0, 3], zeros(8), u32(1), zeros(8), zeros(8), zeros(4),
                                    handler == "soun" ? [1, 0] : [0, 0], zeros(2), matrix, u32(width << 16), u32(height << 16)), media)
        let movie = box("moov", box("mvhd", zeros(12), u32(1000), zeros(4), u32(0x10000), [1, 0], zeros(10), matrix, zeros(24), u32(2)),
                        track, box("mvex", box("trex", zeros(4), u32(1), u32(1), zeros(12))))
        return box("ftyp", Array("iso6".utf8), zeros(4), Array("iso6mp41dash".utf8)) + movie
    }

    /// One piece: `time` is when its first sample is decoded.
    static func fragment(_ samples: [Sample], time: Int, number: Int) -> [UInt8] {
        // Duration, size, flags and offset for each sample.
        var run: [UInt8] = []
        run.reserveCapacity(samples.count * 16)
        var bytes = 0
        for s in samples {
            run += u32(s.duration) + u32(s.data.count) + u32(s.isKey ? 0x2000000 : 0x1010000) + u32(s.offset)
            bytes += s.data.count
        }
        let head = { (offset: Int) in
            box("moof", box("mfhd", zeros(4), u32(number)),
                box("traf", box("tfhd", [0, 2, 0, 0], u32(1)), box("tfdt", [1, 0, 0, 0], u64(time)),
                    box("trun", [1, 0, 0x0F, 1], u32(samples.count), u32(offset), run)))
        }
        var out = head(head(0).count + 8)
        out.reserveCapacity(out.count + bytes + 8)
        out += u32(bytes + 8) + Array("mdat".utf8)
        for s in samples { out += s.data }
        return out
    }
}
