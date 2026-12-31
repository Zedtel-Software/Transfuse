import Foundation

// Live TV on a Diffuse server: the guide in the Live screens' shape, live sessions, and
// recording from the guide.
extension ServerConnection {
    /// How much of the guide the Live TV screens lay out from the current half hour.
    static let guideWindow: TimeInterval = 2.5 * 3600

    /// Reloads programmes from three hours ago to twelve hours ahead, then the lineup.
    func refreshGuide() async {
        guard let api else { return }
        let now = Date()
        if let loaded = try? await api.guide(from: now.addingTimeInterval(-3 * 3600), to: now.addingTimeInterval(12 * 3600)) {
            guide = loaded
            guideLoadedAt = now
        }
        rebuildLineup(now: now)
    }

    /// Empty without a server, or when it has no quote search.
    func quotes(_ term: String) async -> [ServerQuote] {
        guard let api else { return [] }
        return (try? await api.quotes(term)) ?? []
    }

    func sources() async throws -> SharedSources {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        return try await api.sources()
    }

    func saveSources(_ sources: SharedSources) async throws {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        try await api.saveSources(sources)
    }

    func profiles() async throws -> [Profile] {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        return try await api.profiles()
    }

    func saveProfiles(_ profiles: [Profile]) async throws {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        try await api.saveProfiles(profiles)
    }

    func checkPIN(_ pin: String, profile: String) async throws -> TransfuseAPI.PINAnswer {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        return try await api.checkPIN(pin, profile: profile)
    }

    func setPIN(_ pin: String, current: String, profile: String) async throws {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        try await api.setPIN(pin, current: current, profile: profile)
    }

    func removePIN(current: String, profile: String) async throws {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        try await api.removePIN(current: current, profile: profile)
    }

    /// nil from a Diffuse too old to have it.
    func timeWarp() async -> TransfuseAPI.TimeWarp? {
        guard let api else { return nil }
        return try? await api.timeWarp()
    }

    func setTimeWarp(_ minutes: Int, channelID: String) async throws -> TransfuseAPI.TimeWarp {
        guard let api else { throw ServerError(status: 0, message: "Connect Diffuse first.") }
        return try await api.setTimeWarp(channelID: channelID, minutes: minutes)
    }

    /// Has a channel start, then lets it go: the tuner is held for a moment only.
    func warm(_ channel: Channel) async {
        guard let api, let id = channel.serverID, let session = try? await api.watchLive(channelID: id, direct: true) else { return }
        _ = try? await URLSession.shared.data(from: api.livePlaylistURL(for: session))
        try? await api.leaveLive(session)
    }

    func radioStations() async -> [ServerStation] {
        guard let api else { return [] }
        return (try? await api.radioStations()) ?? []
    }

    /// Keeps the lineup's progress current; reloads the guide every 15 minutes. Run from a `.task`.
    func keepGuideFresh() async {
        while !Task.isCancelled {
            if isConnected && !dvrOnly {
                if let loaded = guideLoadedAt, Date().timeIntervalSince(loaded) < 15 * 60 {
                    rebuildLineup(now: .now)
                } else {
                    await refreshGuide()
                }
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func rebuildLineup(now: Date) {
        // The current half hour in local time (also right in half-hour time zones like Newfoundland).
        let calendar = Calendar.current
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        parts.minute = (parts.minute ?? 0) / 30 * 30
        let windowStart = calendar.date(from: parts) ?? now
        let window = DateInterval(start: windowStart, duration: Self.guideWindow)
        let byChannel = Dictionary(grouping: guide, by: \.channelId)
        lineup = channels.map { Self.channel($0, programmes: byChannel[$0.id] ?? [], now: now, window: window) }
        lineupTimes = stride(from: 0.0, to: Self.guideWindow, by: 1800).map { Self.clock(windowStart.addingTimeInterval($0)) }
    }

    /// "8:30" (the guide's style: no AM/PM).
    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", ((parts.hour ?? 0) + 11) % 12 + 1, parts.minute ?? 0)
    }

    static func channel(_ c: ServerChannel, programmes: [ServerProgramme], now: Date, window: DateInterval) -> Channel {
        let sorted = programmes.filter { $0.stop > window.start && $0.start < window.end }.sorted { $0.start < $1.start }
        var blocks: [Programme] = []
        var cursor = window.start
        func gap(until end: Date) {
            guard end.timeIntervalSince(cursor) >= 60 else { return }
            blocks.append(Programme(title: "No guide information", time: "\(clock(cursor)) – \(clock(end))",
                                    weight: end.timeIntervalSince(cursor) / 60, isLive: cursor <= now && now < end,
                                    start: cursor, stop: end))
        }
        for p in sorted where p.stop > cursor {
            let start = max(p.start, cursor), end = min(p.stop, window.end)
            gap(until: start)
            blocks.append(Programme(title: p.title, time: "\(clock(p.start)) – \(clock(p.stop))",
                                    weight: max(end.timeIntervalSince(start) / 60, 1), isLive: p.isOn(at: now),
                                    serverID: p.id, start: p.start, stop: p.stop, subtitle: p.subTitle ?? p.episode,
                                    synopsis: p.description, category: p.category))
            cursor = end
        }
        gap(until: window.end)

        let current = sorted.first { $0.isOn(at: now) }
        let progress = current.map { now.timeIntervalSince($0.start) / max($0.stop.timeIntervalSince($0.start), 1) } ?? 0
        let remaining = current.map { DVRFormat.duration($0.stop.timeIntervalSince(now)) } ?? ""
        var channel = Channel(number: c.number ?? "", name: c.name, category: current?.category ?? c.group ?? "Live TV",
                       programmes: blocks, progress: progress, remaining: remaining,
                       serverID: c.id, logo: c.logo.flatMap { URL(string: $0) })
        channel.catchupDays = c.catchupDays ?? 0
        channel.fromLibrary = c.library == true || c.source == "station" || (c.streamUrl ?? "").contains("/iptv/channel/")
        return channel
    }

    // MARK: Watching

    /// Joins the channel's live session and returns something the player can play.
    func watchLive(_ channel: Channel) async throws -> PlayableVideo {
        guard let api, let id = channel.serverID else { throw ServerError(status: 0, message: "Not connected.") }
        let rewind = UserDefaults.standard.bool(forKey: "timeWarp")
            ? UserDefaults.standard.object(forKey: "timeWarpMinutes") as? Int ?? 60 : 0
        let session: ServerLiveSession
        do {
            session = try await api.watchLive(channelID: id, direct: true, rewind: rewind)
        } catch let error as ServerError where error.status == 400 {
            // An older Diffuse doesn't know the question.
            session = try await api.watchLive(channelID: id)
        }
        let programme = channel.now
        return PlayableVideo(
            title: programme?.serverID != nil ? programme!.title : channel.name,
            subtitle: [channel.number.isEmpty ? nil : channel.number, channel.name, programme?.serverID != nil ? programme?.time : nil]
                .compactMap { $0 }.joined(separator: " · "),
            isLive: true, duration: 1, position: 0,
            programmeStart: Self.clock(session.startedAt),
            url: api.livePlaylistURL(for: session),
            liveSession: session
        )
    }

    /// A past programme out of the provider's archive. It plays from its start like a recording,
    /// with the way back to the channel.
    func watchCatchup(_ channel: Channel, title: String, from start: Date) async throws -> PlayableVideo {
        guard let api, let id = channel.serverID else { throw ServerError(status: 0, message: "Not connected.") }
        let session = try await api.watchLive(channelID: id, from: start)
        var video = PlayableVideo(
            title: title,
            subtitle: [channel.number, channel.name, DVRFormat.when(start)].filter { !$0.isEmpty }.joined(separator: " · "),
            duration: 1,
            // Not 0: a playlist still being fetched would otherwise open at its newest end.
            position: 0.5,
            url: api.livePlaylistURL(for: session),
            liveSession: session
        )
        video.followsChannel = true
        return video
    }

    func keepAlive(_ session: ServerLiveSession) async throws {
        guard let api else { return }
        try await api.keepAlive(session)
    }

    func leave(_ session: ServerLiveSession) async {
        try? await api?.leaveLive(session)
    }

    // MARK: Recording from the guide

    /// The scheduled recording for a guide programme, if any.
    func recordingForProgramme(_ id: String) -> ServerRecording? {
        recordings.first { $0.programmeId == id && ($0.status == .scheduled || $0.status == .recording) }
    }

    /// A series rule that records this programme's slot (same channel, weekday and time).
    func series(for programme: Programme, on channel: Channel) -> ServerSeries? {
        guard let start = programme.start else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute, .weekday], from: start)
        let clock = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let weekday = (parts.weekday ?? 1) - 1
        return series.first { $0.channelId == channel.serverID && $0.startLocal == clock && $0.weekdays.contains(weekday) }
    }

    /// Records just this airing.
    func record(_ programme: Programme, on channel: Channel, force: Bool = false) async throws {
        guard let id = programme.serverID, let start = programme.start, let stop = programme.stop else { return }
        try await schedule(NewServerRecording(title: programme.title, channelId: channel.serverID, programmeId: id,
                                              start: start, durationSeconds: Int(stop.timeIntervalSince(start)), force: force ? true : nil))
    }

    /// Records this programme's slot every week (the server's series rules are time-based).
    func recordSeries(_ programme: Programme, on channel: Channel) async throws {
        guard let start = programme.start, let stop = programme.stop else { return }
        let parts = Calendar.current.dateComponents([.hour, .minute, .weekday], from: start)
        try await scheduleSeries(NewServerSeries(
            title: programme.title, channelId: channel.serverID, weekdays: [(parts.weekday ?? 1) - 1],
            startLocal: String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0),
            durationSeconds: Int(stop.timeIntervalSince(start)), timeZone: TimeZone.current.identifier))
    }
}
