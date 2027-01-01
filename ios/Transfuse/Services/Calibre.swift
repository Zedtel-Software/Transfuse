import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fetches OPDS pages, covers and books from a book server, answering Basic and Digest
/// challenges itself and reusing them for the requests after.
actor OPDSClient {
    /// The only place the username and password are sent.
    private let library: URL
    let username: String?
    private let password: String?
    private let session: URLSession
    private var authenticator: HTTPAuthenticator?

    /// Whether `url` is the library's own host: same name and port, or its HTTPS.
    static func isOwn(_ url: URL, of library: URL) -> Bool {
        guard let host = url.host(), let own = library.host(), host.caseInsensitiveCompare(own) == .orderedSame else { return false }
        func port(_ u: URL) -> Int { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80) }
        let scheme = url.scheme?.lowercased(), expected = library.scheme?.lowercased()
        if scheme == expected { return port(url) == port(library) }
        return expected == "http" && scheme == "https" && port(url) == 443 && port(library) == 80
    }

    init(username: String?, password: String?, library: URL) {
        self.library = library
        let user = username?.isEmpty == true ? nil : username
        self.username = user
        self.password = password
        // The platform answers the first challenge with the credentials (Basic and Digest on
        // Apple; Basic on Linux, whose URLSession otherwise stalls on a Basic 401). Digest that
        // the platform doesn't answer comes back as a 401, handled in `data(from:)`.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration, delegate: CredentialDelegate(username: user, password: password, library: library), delegateQueue: nil)
    }

    /// GET with authentication; throws `ServerError` (401 = wrong or missing credentials).
    func data(from url: URL, timeout: TimeInterval = 30) async throws -> Data {
        var response = try await fetch(url, timeout: timeout)
        if response.1.statusCode == 401, let username, let password, Self.isOwn(response.1.url ?? url, of: library),
           let header = response.1.value(forHTTPHeaderField: "WWW-Authenticate"), let challenge = HTTPAuthChallenge.parse(header),
           authenticator?.challenge != challenge {
            // First challenge, or the server rotated its nonce: answer and retry once.
            authenticator = HTTPAuthenticator(username: username, password: password, challenge: challenge)
            response = try await fetch(url, timeout: timeout)
        }
        let status = response.1.statusCode
        guard (200..<300).contains(status) else {
            let message = status == 401 ? (username == nil ? "This library needs a username and password." : "The username or password wasn't accepted.")
                : status == 404 ? "Not found on the server." : "The server answered \(status)."
            throw ServerError(status: status, message: message)
        }
        return response.0
    }

    func feed(_ url: URL) async throws -> OPDSFeed {
        var feed = try OPDSParser.feed(try await data(from: url), base: url)
        if feed.searchTemplate == nil, let description = feed.openSearchDescription,
           let doc = try? await data(from: description) {
            feed.searchTemplate = OPDSParser.openSearchTemplate(doc, base: description)
        }
        return feed
    }

    /// Downloads to `destination` (replacing it).
    func download(_ url: URL, to destination: URL) async throws {
        let data = try await data(from: url, timeout: 300)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
    }

    private func fetch(_ url: URL, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        if password != nil { try await HomeCheck.shared.allow(url) }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("Transfuse/0.1", forHTTPHeaderField: "User-Agent")
        if authenticator != nil && Self.isOwn(url, of: library) {
            request.setValue(authenticator!.header(method: "GET", uri: HTTPAuthenticator.requestURI(url)), forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ServerError(status: 0, message: "Not an HTTP response.") }
            return (data, http)
        } catch let error as URLError {
            throw ServerError(status: 0, message: error.localizedDescription)
        }
    }
}

/// Supplies the library's credentials once per challenge; after a failure the 401 is returned.
private final class CredentialDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let username: String?
    let password: String?
    let library: URL

    init(username: String?, password: String?, library: URL) {
        self.username = username
        self.password = password
        self.library = library
    }

    /// A redirect to another host doesn't take the sign-in with it.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var request = request
        if let url = request.url, !OPDSClient.isOwn(url, of: library) { request.setValue(nil, forHTTPHeaderField: "Authorization") }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        guard method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest else {
            return completionHandler(.performDefaultHandling, nil)
        }
        let own = task.currentRequest?.url.map { OPDSClient.isOwn($0, of: library) } ?? false
        if let username, let password, own, challenge.previousFailureCount == 0 {
            completionHandler(.useCredential, URLCredential(user: username, password: password, persistence: .forSession))
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }
}

/// The app's Calibre library: address and user (UserDefaults), password (Keychain), the
/// catalog root, search and covers. Foundation-only, so ios/Checks tests it against a real
/// calibre-server.
@MainActor
@Observable
final class CalibreConnection {
    enum State: Equatable {
        case notConfigured, connecting, connected, signedOut
        case offline(String)
    }

    private(set) var state: State = .notConfigured
    private(set) var baseURL: URL?
    private(set) var username: String?
    /// The catalog's first page (Newest, Title, Authors, … in Calibre).
    private(set) var root: OPDSFeed?
    /// Recently added books, for the Books tab.
    private(set) var newest: [OPDSEntry] = []

    @ObservationIgnored private var client: OPDSClient?
    @ObservationIgnored private var covers: [URL: Data] = [:]
    private let defaults: UserDefaults
    private enum Key { static let url = "CalibreURL", user = "CalibreUser" }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: Key.url), let url = URL(string: saved) {
            baseURL = url
            username = defaults.string(forKey: Key.user)
            client = OPDSClient(username: username, password: Keychain.read(account: Self.account(url)), library: url)
            state = .connecting
        }
    }

    var isConnected: Bool { state == .connected }
    var name: String {
        // "calibre Library" is the content server naming itself, not a library of yours.
        if let title = root?.title, title.caseInsensitiveCompare("calibre Library") != .orderedSame { return title }
        return "Calibre"
    }

    private static func account(_ url: URL) -> String { "calibre:" + url.absoluteString }

    /// "books.local" → http://books.local:8080/opds (Calibre's default port); a full catalog
    /// URL (another OPDS server) is kept as it is.
    nonisolated static func catalogURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty,
              parts.scheme == "http" || parts.scheme == "https" else { return nil }
        if parts.port == nil && parts.scheme == "http" && (parts.path.isEmpty || parts.path == "/") { parts.port = 8080 }
        if parts.path.isEmpty || parts.path == "/" { parts.path = "/opds" }
        return parts.url
    }

    /// Signs in (username empty for open libraries) and loads the catalog.
    func connect(to address: String, username: String, password: String) async throws {
        guard let url = Self.catalogURL(address) else { throw ServerError(status: 0, message: "That doesn't look like a server address.") }
        let client = OPDSClient(username: username, password: password, library: url)
        let feed = try await client.feed(url)
        self.client = client
        baseURL = url
        self.username = username.isEmpty ? nil : username
        defaults.set(url.absoluteString, forKey: Key.url)
        defaults.set(self.username, forKey: Key.user)
        if password.isEmpty { Keychain.delete(account: Self.account(url)) } else { Keychain.save(password, account: Self.account(url)) }
        root = feed
        state = .connected
        await loadNewest()
    }

    /// Takes on an address saved elsewhere (Diffuse's, or a fallback). Unlike `connect` it's kept
    /// when the library doesn't answer: forgetting it would lose a saved fallback.
    func adopt(_ saved: SharedSources.Calibre) async {
        guard shared != saved, let url = URL(string: saved.url) else { return }
        if baseURL != url || (username ?? "") != saved.user {
            root = nil
            newest = []
            covers = [:]
        }
        client = OPDSClient(username: saved.user, password: saved.password, library: url)
        baseURL = url
        username = saved.user.isEmpty ? nil : saved.user
        defaults.set(url.absoluteString, forKey: Key.url)
        defaults.set(username, forKey: Key.user)
        if saved.password.isEmpty { Keychain.delete(account: Self.account(url)) } else { Keychain.save(saved.password, account: Self.account(url)) }
        state = .connecting
        await refresh()
    }

    func refresh() async {
        guard let client, let baseURL else { return }
        do {
            root = try await client.feed(baseURL)
            state = .connected
            await loadNewest()
        } catch let error as ServerError where error.status == 401 {
            state = .signedOut
        } catch {
            state = .offline(error.localizedDescription)
        }
    }

    var shared: SharedSources.Calibre? {
        guard let baseURL else { return nil }
        return .init(url: baseURL.absoluteString, user: username ?? "", password: Keychain.read(account: Self.account(baseURL)) ?? "")
    }

    func disconnect() {
        if let baseURL { Keychain.delete(account: Self.account(baseURL)) }
        defaults.removeObject(forKey: Key.url)
        defaults.removeObject(forKey: Key.user)
        baseURL = nil
        username = nil
        client = nil
        root = nil
        newest = []
        covers = [:]
        state = .notConfigured
    }

    /// A catalog page (navigation link, next page…).
    func feed(_ url: URL) async throws -> OPDSFeed {
        guard let client else { throw ServerError(status: 0, message: "Not connected to a library.") }
        return try await client.feed(url)
    }

    /// Books matching `terms` (title, author, tags… as the server searches).
    func search(_ terms: String) async throws -> OPDSFeed {
        guard let template = root?.searchURL(terms) else { throw ServerError(status: 0, message: "This library can't be searched.") }
        return try await feed(template)
    }

    /// A cover or thumbnail (behind the library's sign-in), cached for the session.
    func image(_ url: URL) async -> Data? {
        if let cached = covers[url] { return cached }
        guard let client, let data = try? await client.data(from: url, timeout: 20) else { return nil }
        covers[url] = data
        return data
    }

    func download(_ url: URL, to destination: URL) async throws {
        guard let client else { throw ServerError(status: 0, message: "Not connected to a library.") }
        try await client.download(url, to: destination)
    }

    /// The first page of the newest-first catalog (Calibre's "By Newest").
    private func loadNewest() async {
        guard let root else { return }
        let newestLink = root.entries.first { $0.title.localizedCaseInsensitiveContains("newest") || $0.title.localizedCaseInsensitiveContains("recent") }?.navigation
            ?? root.entries.first?.navigation
        if root.isAcquisition {
            newest = root.entries
        } else if let newestLink, let page = try? await feed(newestLink) {
            newest = page.entries.filter { !$0.acquisitions.isEmpty }
        }
    }
}
