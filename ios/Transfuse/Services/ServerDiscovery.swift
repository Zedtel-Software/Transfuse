import Foundation
import Network
import Observation

/// Finds Transfuse Servers on the local network (Bonjour `_transfuse._tcp`, advertised by the
/// server itself). Each result carries the server's TXT record: its id, version and whether it
/// needs a password. Needs Local Network access (NSBonjourServices lists the type).
@MainActor
@Observable
final class ServerDiscovery {
    struct Found: Identifiable, Hashable, Sendable {
        /// The server's id (stable across address changes), else its service name.
        var id: String
        var name: String
        var requiresPassword: Bool
        var version: String?
        var usesTLS: Bool
        var endpoint: NWEndpoint
    }

    static let serviceType = "_transfuse._tcp"

    private(set) var servers: [Found] = []
    private(set) var isBrowsing = false
    /// Local Network access was turned off for the app (Settings › Privacy › Local Network).
    private(set) var isDenied = false
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap(Self.found).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            Task { @MainActor in self?.servers = found }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isBrowsing = true
                    self.isDenied = false
                case .waiting(let error), .failed(let error):
                    self.isBrowsing = false
                    self.isDenied = Self.isPolicyDenied(error)
                case .cancelled:
                    self.isBrowsing = false
                default:
                    break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        isBrowsing = true
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
    }

    /// Browses for up to `timeout` for the server with this id (after its address changed).
    func find(id: String, timeout: Duration = .seconds(4)) async -> Found? {
        let wasBrowsing = browser != nil
        start()
        defer { if !wasBrowsing { stop() } }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let match = servers.first(where: { $0.id == id }) { return match }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    nonisolated private static func found(_ result: NWBrowser.Result) -> Found? {
        guard case .service(let name, _, _, _) = result.endpoint else { return nil }
        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata { txt = record.dictionary }
        return Found(id: txt["id"] ?? name, name: name, requiresPassword: txt["auth"] == "password", version: txt["version"],
                     usesTLS: txt["tls"] == "1", endpoint: result.endpoint)
    }

    /// kDNSServiceErr_PolicyDenied: the person turned off Local Network access.
    nonisolated private static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return code == -65570 }
        return false
    }

    /// The server's address. Network framework has no resolve call, so a short connection to
    /// the service tells us where it resolved to (IPv4, which works for plain-HTTP servers).
    nonisolated static func resolve(_ found: Found, timeout: TimeInterval = 6) async throws -> URL {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: found.endpoint, using: parameters)
        let queue = DispatchQueue(label: "ca.zedtel.transfuse.resolve")
        let once = Once()
        return try await withCheckedThrowingContinuation { continuation in
            @Sendable func finish(_ result: Result<URL, Error>) {
                guard once.claim() else { return }
                connection.cancel()
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint,
                       let url = URL(string: "\(found.usesTLS ? "https" : "http")://\(Self.hostString(host)):\(port.rawValue)") {
                        finish(.success(url))
                    } else {
                        finish(.failure(ServerError(status: 0, message: "Couldn't find \(found.name)'s address.")))
                    }
                case .failed(let error), .waiting(let error):
                    finish(.failure(ServerError(status: 0, message: "Couldn't reach \(found.name): \(error.localizedDescription)")))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(ServerError(status: 0, message: "\(found.name) didn't answer.")))
            }
        }
    }

    nonisolated private static func hostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address): "\(address)"
        case .ipv6(let address): "[\(address)]"
        case .name(let name, _): name
        @unknown default: "\(host)"
        }
    }
}

/// A flag that's set once, from any thread.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
