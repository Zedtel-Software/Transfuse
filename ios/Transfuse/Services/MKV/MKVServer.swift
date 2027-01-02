import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Hands `MKVStream`s to Apple's player, which only takes HLS from a web address. Listens on this device
/// alone, and every stream has an address nobody can guess.
final class MKVServer: @unchecked Sendable {
    static let shared = MKVServer()

    private let lock = NSLock()
    private var streams: [(key: String, stream: MKVStream)] = []
    private var listener: Int32 = -1
    private var port: UInt16 = 0

    /// The address `stream` plays from. Only the two latest are kept: the one playing, and the next.
    func open(_ stream: MKVStream) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        if listener < 0 { try listen() }
        let key = UUID().uuidString
        streams.append((key, stream))
        if streams.count > 2 { streams.removeFirst() }
        return URL(string: "http://127.0.0.1:\(port)/\(key)/master.m3u8")!
    }

    /// Lets go of a stream and everything it holds in memory.
    func close(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        streams.removeAll { url.path.hasPrefix("/" + $0.key + "/") }
    }

    private func stream(_ key: String) -> MKVStream? {
        lock.lock()
        defer { lock.unlock() }
        return streams.first { $0.key == key }?.stream
    }

    // MARK: Connections

    /// Takes the same port again when there was one, so addresses stay good.
    private func listen() throws {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw MKVError.network("no connection of its own") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && Self.startListening(fd) && getsockname(fd, $0, &length) == 0
            }
        }
        guard bound else {
            _ = Self.end(fd)
            throw MKVError.network("no connection of its own")
        }
        port = UInt16(bigEndian: address.sin_port)
        listener = fd
        Thread.detachNewThread { [self] in accept(on: fd) }
    }

    // The methods here share names with the system's.
    private static func startListening(_ fd: Int32) -> Bool {
        #if canImport(Darwin)
        Darwin.listen(fd, 16) == 0
        #else
        Glibc.listen(fd, 16) == 0
        #endif
    }

    private static func end(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.close(fd)
        #else
        Glibc.close(fd)
        #endif
    }

    private static func take(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
        Darwin.accept(fd, nil, nil)
        #else
        Glibc.accept(fd, nil, nil)
        #endif
    }

    private func accept(on fd: Int32) {
        while true {
            let client = Self.take(fd)
            if client >= 0 {
                var limit = timeval(tv_sec: 60, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                #if canImport(Darwin)
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                #endif
                Thread.detachNewThread { [self] in serve(client) }
                continue
            }
            if errno == EINTR || errno == ECONNABORTED { continue }
            // iOS takes the connection away from an app that was suspended.
            break
        }
        _ = Self.end(fd)
        lock.lock()
        listener = -1
        var back = (try? listen()) != nil
        lock.unlock()
        for _ in 0..<20 where !back {
            Thread.sleep(forTimeInterval: 0.25)
            lock.lock()
            back = listener >= 0 || (try? listen()) != nil
            lock.unlock()
        }
    }

    /// Answers one connection's requests until it closes.
    private func serve(_ client: Int32) {
        defer { _ = Self.end(client) }
        var waiting: [UInt8] = [], buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            while let end = MKVHeader.find([13, 10, 13, 10], in: waiting) {
                let request = String(decoding: waiting[..<end], as: UTF8.self)
                waiting.removeFirst(end + 4)
                guard answer(request, client) else { return }
            }
            guard waiting.count < 65536 else { return }
            let count = recv(client, &buffer, buffer.count, 0)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return }
            waiting += buffer[..<count]
        }
    }

    private func answer(_ request: String, _ client: Int32) -> Bool {
        let lines = request.components(separatedBy: "\r\n"), words = lines[0].split(separator: " ")
        guard words.count >= 2, words[0] == "GET" || words[0] == "HEAD" else { return false }
        let path = words[1].split(separator: "?").first.map(String.init) ?? "", parts = path.split(separator: "/").map(String.init)
        var status = "404 Not Found", reply = MKVStream.Reply(type: "text/plain", body: [])
        if parts.count == 2, let stream = stream(parts[0]) {
            switch wait({ try await stream.reply(to: parts[1]) }) {
            case .success(let found?): (status, reply) = ("200 OK", found)
            case .success(nil): break
            case .failure: status = "502 Bad Gateway"
            }
        }
        var body = reply.body[...], extra = ""
        if status == "200 OK", let asked = lines.first(where: { $0.lowercased().hasPrefix("range:") }),
           let range = Self.range(asked, body.count) {
            extra = "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(body.count)\r\n"
            status = "206 Partial Content"
            body = body[range]
        }
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(reply.type)\r\nContent-Length: \(body.count)\r\nAccept-Ranges: bytes\r\n"
            + extra + "Cache-Control: no-store\r\n\r\n"
        return send(Array(head.utf8)[...], client) && (words[0] == "HEAD" || send(body, client))
    }

    /// The bytes meant by "Range: bytes=10-20", "bytes=10-" or "bytes=-20".
    static func range(_ header: String, _ size: Int) -> Range<Int>? {
        guard let value = header.split(separator: "=").last, header.contains("bytes="), !value.contains(",") else { return nil }
        let ends = value.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard ends.count == 2 else { return nil }
        let range = switch (ends[0], ends[1]) {
        case let (from?, to?): (from, min(to, size - 1))
        case let (from?, nil): (from, size - 1)
        case let (nil, last?): (max(0, size - last), size - 1)
        default: (1, 0)
        }
        return range.0 <= range.1 ? range.0..<range.1 + 1 : nil
    }

    private func send(_ bytes: ArraySlice<UInt8>, _ client: Int32) -> Bool {
        #if canImport(Darwin)
        let flags: Int32 = 0
        #else
        let flags = Int32(MSG_NOSIGNAL)
        #endif
        return bytes.withUnsafeBytes { all in
            var at = 0
            while at < all.count {
                #if canImport(Darwin)
                let sent = Darwin.send(client, all.baseAddress! + at, all.count - at, flags)
                #else
                let sent = Glibc.send(client, all.baseAddress! + at, all.count - at, flags)
                #endif
                if sent < 0, errno == EINTR { continue }
                guard sent > 0 else { return false }
                at += sent
            }
            return true
        }
    }

    private final class Box<T>: @unchecked Sendable { var value: Result<T, Error>! }

    /// Each connection has a thread of its own, so it can wait.
    private func wait<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) -> Result<T, Error> {
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            do { box.value = .success(try await work()) } catch { box.value = .failure(error) }
            done.signal()
        }
        done.wait()
        return box.value
    }
}
