import AVFoundation
import Foundation
import Observation

/// Downloads films and episodes for watching offline. A file iOS plays as it is comes down
/// whole; anything else is converted by Jellyfin and kept as Apple's offline HLS. Both carry
/// on in the background.
@MainActor
@Observable
final class Downloader: NSObject {
    private static let fileSessionID = "ca.zedtel.transfuse.downloads"
    private static let streamSessionID = "ca.zedtel.transfuse.downloads.hls"
    /// Handed over by the app delegate when iOS wakes the app for a finished download.
    static var backgroundCompletions: [String: () -> Void] = [:]

    private(set) var records: [DownloadRecord] = []

    @ObservationIgnored private let store = DownloadStore(folder: URL.applicationSupportDirectory.appendingPathComponent("Downloads", isDirectory: true))
    @ObservationIgnored private var files: URLSession!
    @ObservationIgnored private var streams: AVAssetDownloadURLSession!
    @ObservationIgnored private var tasks: [String: URLSessionTask] = [:]
    @ObservationIgnored private var starting: Set<String> = []
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var syncing = false
    /// Set by the app: how to ask Jellyfin for what's next in the queue.
    @ObservationIgnored var jellyfin: JellyfinConnection?

    override init() {
        super.init()
        records = store.load()
        files = URLSession(configuration: .background(withIdentifier: Self.fileSessionID), delegate: self, delegateQueue: .main)
        streams = AVAssetDownloadURLSession(configuration: .background(withIdentifier: Self.streamSessionID),
                                            assetDownloadDelegate: self, delegateQueue: .main)
        Task { await restore() }
    }

    /// Picks up what iOS kept going while the app was closed.
    private func restore() async {
        var running = await files.allTasks
        running += await streams.allTasks
        for task in running where task.state == .running || task.state == .suspended {
            if let id = task.taskDescription { tasks[id] = task }
        }
        restored = true
        // Listed as downloading with no task: wait a moment for its last callbacks first.
        try? await Task.sleep(for: .seconds(3))
        for id in records.interrupted(running: Set(tasks.keys), starting: starting) {
            update(id) { $0.state = .failed; $0.failure = "The download was interrupted." }
        }
        pump()
        await watchProgress()
    }

    private func watchProgress() async {
        while !Task.isCancelled {
            for (id, task) in tasks {
                let done = task.progress.fractionCompleted
                if let record = records.first(where: { $0.id == id }), record.state == .downloading, abs(record.progress - done) > 0.005 {
                    // Not saved: it's read off the task again after a restart.
                    if let index = records.firstIndex(where: { $0.id == id }) { records[index].progress = done }
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: What there is

    /// Adults see every download; kids only their own.
    func visible(to profile: String, isKid: Bool) -> [DownloadRecord] {
        records.visible(to: profile, isKid: isKid)
    }

    func record(for itemID: String, profile: String, isKid: Bool) -> DownloadRecord? {
        records.record(for: itemID, profile: profile, isKid: isKid)
    }

    func url(_ record: DownloadRecord) -> URL? {
        guard let path = record.path else { return nil }
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func file(_ name: String) -> URL { store.folder.appendingPathComponent(name) }

    func size(_ record: DownloadRecord) -> Int64 {
        guard let url = url(record) else { return 0 }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        let values = try? url.resourceValues(forKeys: keys)
        if values?.isDirectory != true { return Int64(values?.totalFileAllocatedSize ?? 0) }
        let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        var total: Int64 = 0
        while let next = inside?.nextObject() as? URL {
            total += Int64((try? next.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Adding and removing

    func add(_ item: JellyfinItem, profile: String) {
        guard let jellyfin, let server = jellyfin.baseURL?.absoluteString else { return }
        if let old = records.first(where: { $0.itemID == item.id && $0.profile == profile }) {
            guard old.state == .failed else { return }
            remove(old)
        }
        let episode = item.type == "Episode"
        var record = DownloadRecord(
            itemID: item.id, profile: profile, server: server, user: jellyfin.userName ?? "", title: item.name,
            subtitle: episode ? [item.seriesName, item.episodeLabel].compactMap { $0 }.joined(separator: " · ") : JellyfinConnection.meta(item),
            runtime: max(item.runtime, 1))
        record.position = item.isPlayed ? 0 : item.resumePosition
        records.append(record)
        save()
        let poster = jellyfin.posterURL(item)
        Task {
            guard let poster, let (data, _) = try? await URLSession.shared.data(from: poster),
                  records.contains(where: { $0.id == record.id }) else { return }
            let name = item.id + ".jpg"
            try? data.write(to: file(name))
            update(record.id) { $0.artwork = name }
        }
        pump()
    }

    func remove(_ record: DownloadRecord) {
        tasks.removeValue(forKey: record.id)?.cancel()
        let current = records.first { $0.id == record.id } ?? record
        records.removeAll { $0.id == record.id }
        if let url = url(current) { try? FileManager.default.removeItem(at: url) }
        for subtitle in current.subtitles { try? FileManager.default.removeItem(at: file(subtitle.file)) }
        discard(current.stills)
        // Another profile may have the same title and share the picture.
        if let art = current.artwork, !records.contains(where: { $0.artwork == art }) { try? FileManager.default.removeItem(at: file(art)) }
        save()
        pump()
    }

    func removeAll() {
        for record in records { remove(record) }
    }

    /// Starts what's waiting, up to the limit.
    private func pump() {
        guard restored, let jellyfin else { return }
        for id in records.next(from: jellyfin.baseURL?.absoluteString, starting: starting) {
            starting.insert(id)
            Task { await start(id) }
        }
    }

    private func start(_ id: String) async {
        defer { starting.remove(id); pump() }
        guard let jellyfin, let api = jellyfin.api, let record = records.first(where: { $0.id == id }) else { return }
        do {
            let plan = try await api.downloadPlan(itemID: record.itemID)
            update(id) { $0.converts = plan.isHLS }
            // Stays queued until a conversion finishes.
            if plan.isHLS && !records.canConvert(id, starting: starting) { return }
            var saved: [DownloadRecord.Subtitle] = []
            for (number, track) in plan.subtitles.enumerated() {
                guard let (data, response) = try? await URLSession.shared.data(from: track.url),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                let name = "\(UUID().uuidString)-\(number).vtt"
                try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
                try? data.write(to: file(name))
                saved.append(.init(label: track.label, file: name, isDefault: track.isDefault))
            }
            let stills = await fetchStills(itemID: record.itemID, mediaSourceID: plan.mediaSourceID, api: api)
            // Removed while we were asking.
            guard records.contains(where: { $0.id == id }) else {
                for subtitle in saved { try? FileManager.default.removeItem(at: file(subtitle.file)) }
                discard(stills)
                return
            }
            let task: URLSessionTask
            if plan.isHLS {
                let configuration = AVAssetDownloadConfiguration(asset: AVURLAsset(url: plan.url), title: record.title)
                task = streams.makeAssetDownloadTask(downloadConfiguration: configuration)
            } else {
                task = files.downloadTask(with: plan.url)
            }
            task.taskDescription = id
            tasks[id] = task
            update(id) { $0.state = .downloading; $0.mediaSourceID = plan.mediaSourceID; $0.subtitles = saved; $0.stills = stills; $0.failure = nil }
            task.resume()
        } catch {
            update(id) { $0.state = .failed; $0.failure = error.localizedDescription }
        }
    }

    // MARK: Scrubbing thumbnails

    /// Jellyfin's thumbnails for a download, when it has them: all the sheets or none.
    private func fetchStills(itemID: String, mediaSourceID: String, api: JellyfinAPI) async -> Stills? {
        guard let item = try? await api.playbackDetails(itemID: itemID),
              let trickplay = api.trickplay(item, mediaSourceID: mediaSourceID) else { return nil }
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        var names: [String] = []
        for sheet in trickplay.sheets {
            let name = "\(UUID().uuidString).jpg"
            guard let (data, response) = try? await URLSession.shared.data(from: sheet),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? data.write(to: file(name))) != nil else {
                discard(Stills(trickplay, files: names))
                return nil
            }
            names.append(name)
        }
        return Stills(trickplay, files: names)
    }

    private func discard(_ stills: Stills?) {
        for name in stills?.files ?? [] { try? FileManager.default.removeItem(at: file(name)) }
    }

    /// A download's thumbnails, read from this device.
    func trickplay(_ record: DownloadRecord) -> Trickplay? {
        record.stills?.trickplay { file($0) }
    }

    // MARK: Your place

    func watched(_ id: String, to time: TimeInterval) {
        update(id) { $0.watched(to: time) }
    }

    /// Sends what was watched offline to Jellyfin, and picks up what was watched elsewhere.
    func sync() async {
        guard !syncing, let jellyfin, let api = jellyfin.api else { return }
        syncing = true
        defer { syncing = false }
        pump()
        for record in records where record.server == api.baseURL.absoluteString && record.user == jellyfin.userName {
            let item: JellyfinItem
            do {
                item = try await api.item(record.itemID)
            } catch {
                // Unreachable: leave the rest for next time. Anything Jellyfin answered is only about this title.
                if record.unsynced && !DownloadRecord.serverAnswered(error) { return }
                continue
            }
            guard var fresh = records.first(where: { $0.id == record.id }) else { continue }
            let send = fresh.reconcile(serverPosition: item.resumePosition, serverPlayed: item.isPlayed,
                                       serverDate: DownloadRecord.date(item.userData?.lastPlayedDate))
            if send {
                let stream = JellyfinStream(url: api.baseURL, itemID: fresh.itemID, mediaSourceID: fresh.mediaSourceID,
                                            playSessionID: nil, method: .directPlay)
                fresh.unsynced = !(await jellyfin.sendPlace(stream, position: fresh.position))
            }
            update(record.id) { current in
                // Watched again while we were asking: keep the newer place.
                guard current.positionDate == record.positionDate else { return }
                current.position = fresh.position
                current.positionDate = fresh.positionDate
                current.unsynced = fresh.unsynced
            }
        }
        await addMissingStills(api: api, user: jellyfin.userName)
    }

    /// For downloads made before Jellyfin had thumbnails for them.
    private func addMissingStills(api: JellyfinAPI, user: String?) async {
        for record in records where record.state == .done && record.stills == nil
            && record.server == api.baseURL.absoluteString && record.user == user {
            guard let stills = await fetchStills(itemID: record.itemID, mediaSourceID: record.mediaSourceID, api: api) else { continue }
            if records.contains(where: { $0.id == record.id }) {
                update(record.id) { $0.stills = stills }
            } else {
                discard(stills)
            }
        }
    }

    private func update(_ id: String, _ change: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        save()
    }

    private func save() {
        store.save(records)
        var folder = store.folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    private func relative(_ url: URL) -> String { url.relativePath.replacingOccurrences(of: NSHomeDirectory() + "/", with: "") }

    private func arrived(_ task: URLSessionTask, at location: URL) {
        guard let id = task.taskDescription, records.contains(where: { $0.id == id }) else { return }
        if let status = (task.response as? HTTPURLResponse)?.statusCode, status >= 400 {
            update(id) { $0.state = .failed; $0.failure = "The server answered \(status)." }
            return
        }
        let target = file("\(UUID().uuidString).mp4")
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: location, to: target)
            let path = relative(target)
            update(id) { $0.path = path }
        } catch {
            update(id) { $0.state = .failed; $0.failure = error.localizedDescription }
        }
    }

    private func finished(_ task: URLSessionTask, error: Error?) {
        // Removed downloads are no longer listed; a replaced task isn't this record's any more.
        guard let id = task.taskDescription, let record = records.first(where: { $0.id == id }) else { return }
        if let current = tasks[id], current !== task { return }
        tasks[id] = nil
        if let error {
            if let url = url(record) { try? FileManager.default.removeItem(at: url) }
            update(id) { $0.state = .failed; $0.failure = error.localizedDescription; $0.path = nil }
        } else if record.state != .failed {
            let there = url(record) != nil
            update(id) {
                $0.state = there ? .done : .failed
                $0.progress = there ? 1 : 0
                $0.failure = there ? nil : "Nothing was saved."
            }
        }
        pump()
    }
}

extension Downloader: URLSessionDownloadDelegate, AVAssetDownloadDelegate {
    // Both sessions call back on the main queue.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is gone as soon as this returns.
        MainActor.assumeIsolated { arrived(downloadTask, at: location) }
    }

    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        MainActor.assumeIsolated {
            guard let id = assetDownloadTask.taskDescription else { return }
            let path = relative(location)
            update(id) { $0.path = path }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated { finished(task, error: error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            guard let id = session.configuration.identifier else { return }
            Downloader.backgroundCompletions.removeValue(forKey: id)?()
        }
    }
}
