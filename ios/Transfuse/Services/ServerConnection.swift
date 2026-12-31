import Foundation
import Observation

import UIKit

/// The app's link to a Diffuse server: where it is, the session token (Keychain), and the
/// DVR state the screens show. Without a server the DVR screens keep their demo content.
@MainActor
@Observable
final class ServerConnection {
    enum State: Equatable {
        case notConfigured
        case connecting
        case connected
        case needsPassword
        case offline(String)
    }

    private(set) var state: State = .notConfigured
    private(set) var baseURL: URL?
    private(set) var status: ServerStatus?
    private(set) var recordings: [ServerRecording] = []
    private(set) var series: [ServerSeries] = []
    private(set) var conflicts: [ServerConflict] = []
    private(set) var storage: [ServerStorage] = []
    private(set) var channels: [ServerChannel] = []
    /// VPN locations on the server (empty on servers without per-stream routing).
    private(set) var exits: [ServerExit] = []
    private(set) var lastError: String?
    /// XMLTV programmes around now (see ServerConnection+Live).
    var guide: [ServerProgramme] = []
    var guideLoadedAt: Date?
    /// Server channels in the Live TV screens' shape, rebuilt as time passes.
    var lineup: [Channel] = []
    var lineupTimes: [String] = []

    /// The app's active profile: new recordings are theirs, and with `showsEveryone` off the
    /// DVR shows only theirs and everyone's (recordings without a profile).
    var profile: String?
    var showsEveryone = false

    private var token: String?
    private let defaults: UserDefaults
    private static let urlKey = "TransfuseServerURL"
    private static let idKey = "TransfuseServerID"
    private static let remoteKey = "TransfuseServerRemoteURL"
    private static let publicKey = "TransfuseServerPublicURL"

    /// The away-from-home address set in the app; it wins over the server's own public URL.
    private(set) var customRemoteURL: URL?
    /// The address in use when it isn't `baseURL` (away from home).
    private(set) var awayURL: URL?
    @ObservationIgnored private var lastHomeProbe: Date?
    /// Finds the server again on the network when its address changes.
    @ObservationIgnored private let discovery = ServerDiscovery()
    @ObservationIgnored private var lastRelocation: Date?
    /// A server with this one's id, found somewhere else, that wasn't followed.
    @ObservationIgnored private var movedTo: URL?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: Self.urlKey), let url = URL(string: saved) {
            baseURL = url
            token = Keychain.read(account: url.absoluteString)
            HomeCheck.shared.protect(url, id: defaults.string(forKey: Self.idKey))
            state = .connecting
        }
        customRemoteURL = defaults.string(forKey: Self.remoteKey).flatMap(URL.init(string:))
    }

    var api: TransfuseAPI? { (awayURL ?? baseURL).map { TransfuseAPI(baseURL: $0, token: token) } }
    /// Changes when the app switches between the home and away addresses (restarts watching).
    var route: URL? { awayURL ?? baseURL }
    var isAway: Bool { awayURL != nil }

    /// Where the server is reached away from home: set in the app, else the server's public URL.
    var remoteURL: URL? {
        customRemoteURL ?? (status?.publicUrl ?? defaults.string(forKey: Self.publicKey)).flatMap(URL.init(string:))
    }

    /// Sets (or clears, with "") the away-from-home address.
    func setRemoteAddress(_ address: String) throws {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            customRemoteURL = nil
            defaults.removeObject(forKey: Self.remoteKey)
            return
        }
        guard let url = TransfuseAPI.normalise(trimmed) else {
            throw ServerError(status: 0, message: "Enter an address like https://dvr.example.com or nas.tailnet.ts.net.")
        }
        customRemoteURL = url
        defaults.set(url.absoluteString, forKey: Self.remoteKey)
    }
    var isConnected: Bool { state == .connected }
    /// Only recordings: its guide waits until something wants recording.
    var dvrOnly = false
    var name: String { status?.name ?? baseURL?.host() ?? "Diffuse" }
    var tuners: Int { status?.tuners ?? 2 }
    /// Recordings capturing right now (kept current by the event stream).
    var busyTuners: Int { recordings.filter { $0.status == .recording }.count }

    // MARK: Derived lists

    /// Finished recordings and the ones recording now, newest first.
    var library: [ServerRecording] {
        recordings.filter { $0.hasVideo && isMine($0.profile) }.sorted { $0.start > $1.start }
    }

    var upcoming: [ServerRecording] {
        recordings.filter { $0.status == .scheduled && isMine($0.profile) }.sorted { $0.start < $1.start }
    }

    var activeSeries: [ServerSeries] {
        series.filter { $0.isActive && isMine($0.profile) }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func series(_ id: String) -> ServerSeries? { series.first { $0.id == id } }

    /// Whether something belongs on this profile's screens.
    func isMine(_ owner: String?) -> Bool {
        guard !showsEveryone, let profile, let owner, !owner.isEmpty else { return true }
        return owner.caseInsensitiveCompare(profile) == .orderedSame
    }

    var activeStorage: ServerStorage? { storage.first(where: \.active) ?? storage.first }

    func recording(_ id: String) -> ServerRecording? { recordings.first { $0.id == id } }

    // MARK: Connecting

    /// Connects to `address` ("nas.local", "192.168.1.20:8000", "https://dvr.example.com"),
    /// signing in with `password` when the server asks for one.
    func connect(to address: String, username: String = "", password: String) async throws {
        guard let url = TransfuseAPI.normalise(address) else {
            throw ServerError(status: 0, message: "Enter the server's address, like nas.local or 192.168.1.20.")
        }
        let previous = state
        state = .connecting
        var api = TransfuseAPI(baseURL: url, token: nil)
        do {
            let status = try await api.status()
            if status.passwordRequired {
                guard !password.isEmpty else {
                    state = .needsPassword
                    throw ServerError(status: 401, message: "\(status.name) needs its password.")
                }
                api.token = try await api.login(username: username, password: password, client: UIDevice.current.name)
            }
            // Another server: the old one's away address and notification sign-up don't apply.
            if defaults.string(forKey: Self.idKey) != status.id {
                customRemoteURL = nil
                defaults.removeObject(forKey: Self.remoteKey)
                defaults.removeObject(forKey: Self.publicKey)
                self.status = nil
            }
            awayURL = nil
            registeredDevice = nil
            baseURL = url
            token = api.token
            defaults.set(url.absoluteString, forKey: Self.urlKey)
            defaults.set(status.id, forKey: Self.idKey)
            HomeCheck.shared.protect(url, id: status.id)
            if let token { Keychain.save(token, account: url.absoluteString) } else { Keychain.delete(account: url.absoluteString) }
            await refresh()
        } catch {
            if baseURL == nil {
                state = (error as? ServerError)?.isUnauthorized == true ? .needsPassword : .notConfigured
            } else {
                state = previous // still linked to the server we had
            }
            throw error
        }
    }

    /// Takes this device off the server's notification list and signs out, before the app
    /// forgets how to.
    func forget(device: String?) async {
        if let api, let device { try? await api.deleteDevice(device) }
        await disconnect()
    }

    func disconnect() async {
        if let api, token != nil { try? await api.logout() }
        if let baseURL { Keychain.delete(account: baseURL.absoluteString) }
        defaults.removeObject(forKey: Self.urlKey)
        defaults.removeObject(forKey: Self.idKey)
        defaults.removeObject(forKey: Self.remoteKey)
        defaults.removeObject(forKey: Self.publicKey)
        customRemoteURL = nil
        awayURL = nil
        registeredDevice = nil
        baseURL = nil
        token = nil
        HomeCheck.shared.protect(nil, id: nil)
        status = nil
        recordings = []
        series = []
        conflicts = []
        storage = []
        channels = []
        exits = []
        guide = []
        guideLoadedAt = nil
        lineup = []
        lineupTimes = []
        state = .notConfigured
    }

    // MARK: VPN exits

    func vpnExit(_ id: String?) -> ServerExit? { id.flatMap { id in exits.first { $0.id == id } } }

    /// Routes a channel through an exit (nil = directly).
    func setExit(_ exit: String?, for channelID: String) async throws {
        guard let api else { return }
        try await api.setExit(exit, forChannels: [channelID])
        if let i = channels.firstIndex(where: { $0.id == channelID }) { channels[i].exit = exit }
    }

    func addExit(_ new: NewServerExit) async throws {
        guard let api else { return }
        let exit = try await api.createExit(new)
        exits = (exits + [exit]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Deletes an exit; the server sends its channels back to direct.
    func deleteExit(_ id: String) async throws {
        guard let api else { return }
        try await api.deleteExit(id)
        exits.removeAll { $0.id == id }
        for i in channels.indices where channels[i].exit == id { channels[i].exit = nil }
    }

    func checkExit(_ id: String) async throws -> ServerExitLocation {
        guard let api else { throw ServerError(status: 0, message: "Not connected to a Diffuse server.") }
        return try await api.checkExit(id)
    }

    /// `url` played through `exit` via the server's relay; nil when that isn't possible (not
    /// connected, or the exit is gone), so callers can say so rather than play unprotected.
    func relayURL(_ url: URL, exit: String) -> URL? {
        guard let api, isConnected, exits.contains(where: { $0.id == exit }) else { return nil }
        return api.relayURL(url, exit: exit)
    }

    /// Reloads everything the DVR screens show.
    func refresh() async { await reload(tryingOtherRoute: true) }

    /// `tryingOtherRoute` only once: when home and away both answer but reloading keeps
    /// failing, it mustn't go back and forth for ever.
    private func reload(tryingOtherRoute: Bool) async {
        await returnHomeIfPossible()
        guard let api else { return }
        do {
            async let status = api.status()
            async let recordings = api.recordings()
            async let series = api.series()
            async let conflicts = api.conflicts()
            async let storage = api.storage()
            async let channels = api.channels()
            let s = try await status
            guard !s.passwordRequired || s.signedIn else {
                state = .needsPassword
                return
            }
            self.status = s
            defaults.set(s.publicUrl, forKey: Self.publicKey)
            self.recordings = try await recordings
            self.series = try await series.filter { $0.cancelled != true }
            self.conflicts = try await conflicts.conflicts
            self.storage = try await storage
            self.channels = try await channels
            // Older servers have no exits endpoint.
            exits = s.vpnExits == true ? ((try? await api.exits()) ?? exits) : []
            lastError = nil
            movedTo = nil
            state = .connected
            if !dvrOnly { await refreshGuide() }
        } catch let error as ServerError where error.isUnauthorized {
            state = .needsPassword
        } catch {
            lastError = error.localizedDescription
            state = .offline(error.localizedDescription)
            guard tryingOtherRoute else { return }
            if await switchRoute() {
                await reload(tryingOtherRoute: false)
            } else if let movedTo {
                state = .offline("Diffuse may have moved to \(movedTo.host() ?? movedTo.absoluteString). If that's yours, connect to it again.")
            }
        }
    }

    // MARK: Push notifications

    @ObservationIgnored private var registeredDevice: ServerDevice?

    /// Tells the server where to send notifications (or that this device wants none).
    func syncPush(token: String?, on: Bool, events: Set<String>, profile: String?) async {
        guard isConnected, let api, let token else { return }
        if !on {
            if registeredDevice != nil || defaults.bool(forKey: "PushRegistered") {
                try? await api.deleteDevice(token)
                registeredDevice = nil
                defaults.set(false, forKey: "PushRegistered")
            }
            return
        }
        let device = ServerDevice(token: token, environment: PushNotifications.environment, name: UIDevice.current.name,
                                  profile: profile, events: events.sorted())
        guard device != registeredDevice else { return }
        if (try? await api.registerDevice(device)) != nil {
            registeredDevice = device
            defaults.set(true, forKey: "PushRegistered")
        }
    }

    func testPush(token: String) async throws {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        try await api.testDevice(token)
    }

    /// The network changed (Wi-Fi ↔ cellular): look again for the best address.
    func networkChanged() async {
        lastHomeProbe = nil
        HomeCheck.shared.forget()
        await refresh()
    }

    /// The current address stopped answering: try the other one (home ↔ away), then Bonjour.
    private func switchRoute() async -> Bool {
        if isAway {
            if let home = baseURL, await answers(home) {
                awayURL = nil
                return true
            }
            return false
        }
        if let remote = remoteURL, remote != baseURL, await answers(remote) {
            awayURL = remote
            return true
        }
        return await relocate()
    }

    /// Away from home, checks now and then whether the home address answers again (it's
    /// faster, and recordings stream without leaving the house).
    private func returnHomeIfPossible() async {
        guard isAway, let home = baseURL, lastHomeProbe.map({ Date().timeIntervalSince($0) > 30 }) ?? true else { return }
        lastHomeProbe = Date()
        if await answers(home, timeout: 2) { awayURL = nil }
    }

    /// Whether this server (same id) answers at `url`.
    private func answers(_ url: URL, timeout: TimeInterval = 5) async -> Bool {
        guard let status = try? await TransfuseAPI(baseURL: url).status(timeout: timeout) else { return false }
        guard let id = defaults.string(forKey: Self.idKey) else { return true }
        return status.id == id
    }

    /// When the saved address stops answering, looks for the same server (by id) on the local
    /// network and moves to where it is now (a new DHCP address). At most once a minute.
    private func relocate() async -> Bool {
        guard let id = defaults.string(forKey: Self.idKey), let old = baseURL,
              lastRelocation.map({ Date().timeIntervalSince($0) > 60 }) ?? true else { return false }
        lastRelocation = Date()
        guard let found = await discovery.find(id: id), let url = try? await ServerDiscovery.resolve(found), url != old,
              let status = try? await TransfuseAPI(baseURL: url).status(), status.id == id else { return false }
        // Anything on the network can claim to be this server, so a signed-in device doesn't
        // follow on its own: the sign-in would go with it.
        guard token == nil else {
            movedTo = url
            return false
        }
        Keychain.delete(account: old.absoluteString)
        baseURL = url
        defaults.set(url.absoluteString, forKey: Self.urlKey)
        HomeCheck.shared.protect(url, id: id)
        return true
    }

    /// Keeps `recordings` current from the server's event stream; reconnects after drops.
    /// Run from a `.task` while the app is in the foreground.
    /// Restart it when `baseURL` changes (`.task(id:)`).
    func watch() async {
        while !Task.isCancelled {
            guard baseURL != nil else { return }
            if state != .connected { await refresh() }
            guard state == .connected, let api else {
                try? await Task.sleep(for: .seconds(10))
                continue
            }
            do {
                for try await recording in api.events() { apply(recording) }
            } catch {
                if Task.isCancelled { return }
            }
            // The stream ended: catch up on anything missed, then listen again.
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await refresh() }
        }
    }

    private func apply(_ recording: ServerRecording) {
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[index] = recording
        } else {
            recordings.append(recording)
        }
        if recording.status == .recording || recording.status == .scheduled || recording.isFinished {
            Task { if let api { conflicts = (try? await api.conflicts().conflicts) ?? conflicts } }
        }
    }

    // MARK: Actions

    @discardableResult
    func schedule(_ new: NewServerRecording) async throws -> ServerRecording {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        var new = new
        if new.profile == nil { new.profile = profile }
        let recording = try await api.schedule(new)
        apply(recording)
        conflicts = (try? await api.conflicts().conflicts) ?? conflicts
        return recording
    }

    func scheduleSeries(_ new: NewServerSeries) async throws {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        var new = new
        if new.profile == nil { new.profile = profile }
        _ = try await api.scheduleSeries(new)
        await refresh()
    }

    /// Edits a series; its next episode is rescheduled to match.
    func updateSeries(_ id: String, _ patch: ServerSeriesPatch) async throws {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        let updated = try await api.updateSeries(id, patch)
        if let i = series.firstIndex(where: { $0.id == id }) { series[i] = updated }
        await refresh()
    }

    /// Moves a recording to the active profile, or to everyone's ("").
    func setProfile(_ profile: String, for id: String) async throws {
        guard let api else { return }
        apply(try await api.setProfile(profile, forRecording: id))
    }

    func stop(_ id: String) async throws {
        guard let api else { return }
        apply(try await api.stop(id))
    }

    func cancel(_ id: String) async throws {
        guard let api else { return }
        apply(try await api.cancel(id))
        conflicts = (try? await api.conflicts().conflicts) ?? conflicts
    }

    func cancelSeries(_ id: String) async throws {
        guard let api else { return }
        try await api.cancelSeries(id)
        await refresh()
    }

    func delete(_ id: String) async throws {
        guard let api else { return }
        try await api.delete(id)
        recordings.removeAll { $0.id == id }
        storage = (try? await api.storage()) ?? storage
    }

    func useStorage(_ id: String) async throws {
        guard let api else { return }
        storage = try await api.setActiveStorage(id)
    }

    func rcloneInfo() async throws -> ServerRcloneInfo {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        return try await api.rcloneInfo()
    }

    /// Adds storage (the server checks it first); `use` makes new recordings go there.
    @discardableResult
    func addStorage(_ new: NewServerStorage, use: Bool) async throws -> ServerStorage {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        let added = try await api.addStorage(new)
        if use {
            storage = try await api.setActiveStorage(added.id)
        } else {
            storage = (try? await api.storage()) ?? storage + [added]
        }
        return added
    }

    /// Tries a target for real (rclone remotes are contacted) and updates its row.
    func checkStorage(_ id: String) async throws -> ServerStorage {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        let checked = try await api.checkStorage(id)
        if let i = storage.firstIndex(where: { $0.id == id }) { storage[i] = checked }
        return checked
    }

    func removeStorage(_ id: String) async throws {
        guard let api else { return }
        try await api.deleteStorage(id)
        storage = (try? await api.storage()) ?? storage.filter { $0.id != id }
    }

    /// Starts (or reuses) an export, waits for it, and downloads it to a temporary file.
    func exportFile(_ recording: ServerRecording, format: String, progress: @escaping @MainActor (String) -> Void) async throws -> URL {
        guard let api else { throw ServerError(status: 0, message: "Not connected.") }
        var export = try await api.startExport(recording.id, format: format)
        progress("Preparing \(format.uppercased()) on \(name)…")
        while export.status == "queued" || export.status == "running" {
            try await Task.sleep(for: .seconds(1))
            export = try await api.export(export.id)
        }
        guard export.status == "ready" else {
            throw ServerError(status: 500, message: export.error ?? "The export failed.")
        }
        progress("Downloading \(ByteCountFormatter.string(fromByteCount: export.bytes, countStyle: .file))…")
        return try await api.download(export, suggestedName: recording.title)
    }

    // MARK: Playback

    func playable(_ recording: ServerRecording) -> PlayableVideo? {
        guard let url = api?.playlistURL(for: recording) else { return nil }
        let duration = max(recording.capturedSeconds, 1)
        let segments = (recording.commercials ?? []).map {
            SkipSegment(kind: .commercial, start: min($0.start / duration, 1), end: min($0.end / duration, 1))
        }
        return PlayableVideo(
            title: recording.title,
            subtitle: [recording.channelName, recording.start.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "),
            duration: duration, position: 0, segments: segments, url: url,
            isGrowing: recording.status == .recording
        )
    }
}
