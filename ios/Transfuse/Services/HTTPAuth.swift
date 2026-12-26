import Foundation

/// HTTP Basic and Digest authentication done by the app itself: Calibre's content server uses
/// Digest over plain HTTP by default, and Linux Foundation (ios/Checks) doesn't answer Digest
/// challenges, so one code path covers both platforms.
enum HTTPAuthChallenge: Equatable, Sendable {
    case basic
    case digest(realm: String, nonce: String, qop: String?, opaque: String?, algorithm: String?)

    /// Parses a WWW-Authenticate header; prefers Digest when both are offered.
    static func parse(_ header: String) -> HTTPAuthChallenge? {
        let lower = header.lowercased()
        if let range = lower.range(of: "digest ") {
            let params = parameters(String(header[range.upperBound...]))
            guard let realm = params["realm"], let nonce = params["nonce"] else { return nil }
            // qop may list several ("auth,auth-int"); this client does "auth".
            let qop = params["qop"].map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                .flatMap { $0.contains("auth") ? "auth" : nil }
            return .digest(realm: realm, nonce: nonce, qop: qop, opaque: params["opaque"], algorithm: params["algorithm"])
        }
        return lower.contains("basic") ? .basic : nil
    }

    /// key=value and key="quoted, value" pairs.
    static func parameters(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        var i = s.startIndex
        while i < s.endIndex {
            while i < s.endIndex, s[i] == " " || s[i] == "," { i = s.index(after: i) }
            guard let eq = s[i...].firstIndex(of: "=") else { break }
            let key = s[i..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            i = s.index(after: eq)
            var value = ""
            if i < s.endIndex, s[i] == "\"" {
                i = s.index(after: i)
                while i < s.endIndex, s[i] != "\"" {
                    if s[i] == "\\", s.index(after: i) < s.endIndex { i = s.index(after: i) }
                    value.append(s[i])
                    i = s.index(after: i)
                }
                if i < s.endIndex { i = s.index(after: i) }
            } else {
                let end = s[i...].firstIndex(of: ",") ?? s.endIndex
                value = s[i..<end].trimmingCharacters(in: .whitespaces)
                i = end
            }
            out[key] = value
        }
        return out
    }
}

struct HTTPAuthenticator: Sendable {
    var username: String
    var password: String
    var challenge: HTTPAuthChallenge
    private var nonceCount = 0

    init(username: String, password: String, challenge: HTTPAuthChallenge) {
        self.username = username
        self.password = password
        self.challenge = challenge
    }

    /// The Authorization header for a request; `uri` is the request target (path and query).
    mutating func header(method: String, uri: String, cnonce: String = HTTPAuthenticator.makeCnonce()) -> String {
        switch challenge {
        case .basic:
            return "Basic " + Data("\(username):\(password)".utf8).base64EncodedString()
        case let .digest(realm, nonce, qop, opaque, algorithm):
            nonceCount += 1
            let nc = String(format: "%08x", nonceCount)
            let sess = algorithm?.uppercased() == "MD5-SESS"
            var ha1 = MD5.hex("\(username):\(realm):\(password)")
            if sess { ha1 = MD5.hex("\(ha1):\(nonce):\(cnonce)") }
            let ha2 = MD5.hex("\(method):\(uri)")
            let response = qop != nil ? MD5.hex("\(ha1):\(nonce):\(nc):\(cnonce):auth:\(ha2)") : MD5.hex("\(ha1):\(nonce):\(ha2)")
            var parts = ["username=\"\(username)\"", "realm=\"\(realm)\"", "nonce=\"\(nonce)\"", "uri=\"\(uri)\"", "response=\"\(response)\""]
            if let algorithm { parts.append("algorithm=\(algorithm)") }
            if qop != nil { parts += ["qop=auth", "nc=\(nc)", "cnonce=\"\(cnonce)\""] }
            if let opaque { parts.append("opaque=\"\(opaque)\"") }
            return "Digest " + parts.joined(separator: ", ")
        }
    }

    static func makeCnonce() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// The request target as sent: path plus query.
    static func requestURI(_ url: URL) -> String {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.path }
        let path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        return parts.percentEncodedQuery.map { "\(path)?\($0)" } ?? path
    }
}

/// MD5 (RFC 1321), only for HTTP Digest authentication.
enum MD5 {
    static func hex(_ string: String) -> String {
        digest(Array(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static let s: [UInt32] = [7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
                                      5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
                                      4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
                                      6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21]
    private static let k: [UInt32] = (0..<64).map { UInt32(truncatingIfNeeded: Int64(abs(sin(Double($0 + 1))) * 4_294_967_296)) }

    static func digest(_ message: [UInt8]) -> [UInt8] {
        var bytes = message
        let bitLength = UInt64(message.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for i in 0..<8 { bytes.append(UInt8((bitLength >> (8 * UInt64(i))) & 0xff)) }

        var a0: UInt32 = 0x67452301, b0: UInt32 = 0xefcdab89, c0: UInt32 = 0x98badcfe, d0: UInt32 = 0x10325476
        for chunk in stride(from: 0, to: bytes.count, by: 64) {
            var m = [UInt32](repeating: 0, count: 16)
            for i in 0..<16 {
                let j = chunk + i * 4
                m[i] = UInt32(bytes[j]) | UInt32(bytes[j + 1]) << 8 | UInt32(bytes[j + 2]) << 16 | UInt32(bytes[j + 3]) << 24
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                var f: UInt32
                let g: Int
                switch i {
                case 0..<16: f = (b & c) | (~b & d); g = i
                case 16..<32: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 32..<48: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ k[i] &+ m[g]
                a = d
                d = c
                c = b
                b = b &+ (f << s[i] | f >> (32 - s[i]))
            }
            a0 = a0 &+ a; b0 = b0 &+ b; c0 = c0 &+ c; d0 = d0 &+ d
        }
        return [a0, b0, c0, d0].flatMap { v in (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xff) } }
    }
}
