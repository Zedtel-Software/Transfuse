import Foundation

// The playlist and guide in the Live TV screens' shape, laid out like a Diffuse server's.
extension IPTVSource {
    func rebuildLineup(now: Date = .now) {
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        parts.minute = (parts.minute ?? 0) / 30 * 30
        let windowStart = calendar.date(from: parts) ?? now
        let window = DateInterval(start: windowStart, duration: ServerConnection.guideWindow)
        lineup = channels.map { entry in
            let listings = (programmes[entry.guideID ?? ""] ?? []).map {
                ServerProgramme(id: "", channelId: entry.id, title: $0.title, subTitle: $0.subtitle, description: $0.summary,
                                category: $0.category, start: $0.start, stop: $0.stop)
            }
            var channel = ServerConnection.channel(
                ServerChannel(id: entry.id, number: entry.number, name: entry.name, group: entry.group),
                programmes: listings, now: now, window: window)
            // Not on a server: nothing to tune or record there.
            channel.serverID = nil
            let art = Dictionary((programmes[entry.guideID ?? ""] ?? []).compactMap { p in p.icon.map { (p.start, $0) } },
                                 uniquingKeysWith: { first, _ in first })
            channel.programmes = channel.programmes.map { block in
                var p = block
                p.serverID = nil
                p.artwork = p.start.flatMap { art[$0] }
                return p
            }
            channel.logo = entry.logo
            channel.streamURL = entry.stream
            channel.fromLibrary = entry.stream.absoluteString.contains("/iptv/channel/")
            return channel
        }
        lineupTimes = stride(from: 0.0, to: ServerConnection.guideWindow, by: 1800)
            .map { ServerConnection.clock(windowStart.addingTimeInterval($0)) }
    }

    /// Loads, then keeps progress current and fetches the guide again every three hours. Run from a `.task`.
    func keepFresh() async {
        while !Task.isCancelled {
            if isConfigured {
                if loadedAt.map({ Date().timeIntervalSince($0) > 3 * 3600 }) ?? true { await refresh() }
                rebuildLineup()
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }
}
