import Foundation

/// Text subtitles as WebVTT.
enum MKVSubtitles {
    struct Cue: Sendable, Hashable {
        /// Nanoseconds on the player's clock.
        var start: Int64
        var end: Int64
        var text: String
    }

    static func canRead(_ codec: String) -> Bool {
        ["S_TEXT/UTF8", "S_TEXT/ASCII", "S_TEXT/ASS", "S_TEXT/SSA", "S_ASS", "S_SSA", "S_TEXT/WEBVTT"].contains(codec)
    }

    /// The words of one subtitle, without the styling WebVTT doesn't know.
    static func text(_ data: [UInt8], codec: String) -> String? {
        var text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        if codec.contains("ASS") || codec.contains("SSA") {
            // Order, layer, style, name, three margins, effect, then the words, which may hold commas.
            let fields = text.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
            guard fields.count == 9 else { return nil }
            text = String(fields[8])
            // Shapes drawn with coordinates.
            if text.range(of: #"\\p[1-9]"#, options: .regularExpression) != nil { return nil }
            text = text.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: " ")
        }
        text = text.replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
        // Bold, italic and underline stay; any other tag goes, and a loose < or & is only a character.
        text = text.replacingOccurrences(of: #"</?(?![biuBIU]>)[A-Za-z][^<>]*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"&(?!(amp|lt|gt|nbsp|lrm|rlm);)"#, with: "&amp;", options: .regularExpression)
            .replacingOccurrences(of: #"<(?!/?[biuBIU]>)"#, with: "&lt;", options: .regularExpression)
            .replacingOccurrences(of: "-->", with: "→")
        // An empty line would end the subtitle early.
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    static func webVTT(_ cues: [Cue]) -> String {
        var out = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000\n"
        for cue in cues.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            out += "\n\(clock(cue.start)) --> \(clock(max(cue.end, cue.start + 1_000_000)))\n\(cue.text)\n"
        }
        return out
    }

    private static func clock(_ time: Int64) -> String {
        let ms = max(0, time) / 1_000_000
        return String(format: "%02d:%02d:%02d.%03d", Int(ms / 3_600_000), Int(ms / 60_000 % 60), Int(ms / 1000 % 60), Int(ms % 1000))
    }
}
