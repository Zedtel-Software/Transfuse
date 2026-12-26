import Foundation
import Network

/// Whether the current route is metered (cellular, personal hotspot) or in Low Data Mode, which
/// picks the Jellyfin streaming limit.
enum NetworkPath {
    static func expensiveUpdates() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in continuation.yield(path.isExpensive || path.isConstrained) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "ca.zedtel.transfuse.network-path"))
        }
    }

    /// Fires when the route changes (joining or leaving Wi-Fi, cellular taking over), so
    /// servers reached at home and away can switch addresses.
    static func routeChanges() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            let last = Last()
            monitor.pathUpdateHandler = { path in
                let key = "\(path.status)|\(path.availableInterfaces.map(\.name))"
                if last.swap(key) != nil { continuation.yield() } // not the first report
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "ca.zedtel.transfuse.route"))
        }
    }
}

/// The previous path, read and written from the monitor's queue.
private final class Last: @unchecked Sendable {
    private var value: String?

    /// Stores `new`, returning the old value when the path really changed (nil otherwise
    /// for repeats, and on the first call).
    func swap(_ new: String) -> String? {
        defer { value = new }
        guard let old = value, old != new else { return nil }
        return old
    }
}
