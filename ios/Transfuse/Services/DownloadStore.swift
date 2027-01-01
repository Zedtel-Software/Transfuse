import Foundation

/// Scrubbing thumbnails kept with a download: Jellyfin's tile sheets, as files in the downloads
/// folder. Names rather than addresses, as the folder moves between launches.
struct Stills: Codable, Hashable, Sendable {
    var width: Int
    var height: Int
    var columns: Int
    var rows: Int
    var count: Int
    var interval: TimeInterval
    /// Tile sheets in order.
    var files: [String]

    init(_ trickplay: Trickplay, files: [String]) {
        (width, height, columns, rows) = (trickplay.width, trickplay.height, trickplay.columns, trickplay.rows)
        (count, interval) = (trickplay.count, trickplay.interval)
        self.files = files
    }

    func trickplay(file: (String) -> URL) -> Trickplay {
        Trickplay(width: width, height: height, columns: columns, rows: rows, count: count,
                  interval: interval, sheets: files.map(file))
    }
}

/// A film or episode kept on this device: what it is, where its files are, and your place in it.
struct DownloadRecord: Codable, Identifiable, Hashable, Sendable {
    enum State: String, Codable, Sendable { case queued, downloading, done, failed }
    struct Subtitle: Codable, Hashable, Sendable {
        var label: String
        /// In the downloads folder.
        var file: String
        var isDefault = false
    }

    var itemID: String
    /// The profile that asked for it. Kids only see their own.
    var profile: String
    /// The Jellyfin it came from: your place only goes back there.
    var server: String
    var user: String
    var title: String
    var subtitle: String
    var runtime: TimeInterval
    var mediaSourceID = ""
    var state = State.queued
    var progress: Double = 0
    var failure: String?
    /// The video, relative to the app's home folder (which moves between launches).
    var path: String?
    var artwork: String?
    var subtitles: [Subtitle] = []
    /// Nil until Jellyfin has some to give.
    var stills: Stills?
    var position: TimeInterval = 0
    var positionDate: Date?
    /// Watched further here than Jellyfin has been told.
    var unsynced = false
    var added = Date()
    /// Jellyfin has to convert it; nil until it's been asked.
    var converts: Bool?

    var id: String { itemID + "|" + profile }

    /// Where playing picks up: nothing saved, or all but finished, starts over.
    var resumePosition: TimeInterval { position < runtime * 0.95 ? position : 0 }

    mutating func watched(to time: TimeInterval, at date: Date = Date()) {
        position = max(time, 0)
        positionDate = date
        unsynced = true
    }

    /// Jellyfin's place against ours: the newer one wins. True when ours should be sent.
    mutating func reconcile(serverPosition: TimeInterval, serverPlayed: Bool, serverDate: Date?) -> Bool {
        if unsynced, let mine = positionDate, serverDate.map({ mine > $0 }) ?? true { return true }
        position = serverPlayed ? 0 : serverPosition
        positionDate = serverDate
        unsynced = false
        return false
    }

    /// Whether asking about a title failed with an answer from the server (the title is gone, say),
    /// rather than because the server couldn't be reached.
    static func serverAnswered(_ error: Error) -> Bool { ((error as? ServerError)?.status ?? 0) > 0 }

    /// Jellyfin writes "2026-12-31T21:05:07.1234567Z"; seconds are close enough.
    static func date(_ text: String?) -> Date? {
        guard let text, text.count >= 19 else { return nil }
        return ISO8601DateFormatter().date(from: String(text.prefix(19)) + "Z")
    }
}

extension [DownloadRecord] {
    /// Adults see every download; kids only their own. Newest first.
    func visible(to profile: String, isKid: Bool) -> [DownloadRecord] {
        filter { !isKid || $0.profile == profile }.sorted { $0.added > $1.added }
    }

    /// The copy of a title to play: your own before anyone else's.
    func record(for itemID: String, profile: String, isKid: Bool) -> DownloadRecord? {
        let mine = visible(to: profile, isKid: isKid).filter { $0.itemID == itemID }
        return mine.first { $0.profile == profile } ?? mine.first
    }

    /// How many download at once, and how many of those the server may be converting.
    static var downloadLimit: Int { 4 }
    static var conversionLimit: Int { 2 }

    /// Downloading, or about to: how many of `records` the server is converting.
    private func converting(_ starting: Set<String>) -> Int {
        filter { $0.converts == true && ($0.state == .downloading || starting.contains($0.id)) }.count
    }

    /// The queued downloads to start now, oldest first. `starting` are being set up already.
    func next(from server: String?, starting: Set<String>) -> [String] {
        var free = Self.downloadLimit - filter { $0.state == .downloading }.count - starting.count
        var conversions = Self.conversionLimit - converting(starting)
        var picked: [String] = []
        for record in sorted(by: { $0.added < $1.added })
            where free > 0 && record.state == .queued && record.server == server && !starting.contains(record.id) {
            if record.converts == true {
                // No room to convert it: what comes after may not need converting.
                guard conversions > 0 else { continue }
                conversions -= 1
            }
            free -= 1
            picked.append(record.id)
        }
        return picked
    }

    /// Once Jellyfin has said it must convert `id`: whether there's room for that now.
    func canConvert(_ id: String, starting: Set<String>) -> Bool {
        filter { $0.id != id }.converting(starting) < Self.conversionLimit
    }

    /// Listed as downloading, with nothing doing it any more.
    func interrupted(running: Set<String>, starting: Set<String>) -> [String] {
        filter { $0.state == .downloading && !running.contains($0.id) && !starting.contains($0.id) }.map(\.id)
    }
}

/// The list of downloads, saved beside the files.
struct DownloadStore: Sendable {
    var folder: URL
    private var index: URL { folder.appendingPathComponent("index.json") }

    func load() -> [DownloadRecord] {
        guard let data = try? Data(contentsOf: index) else { return [] }
        return (try? JSONDecoder().decode([DownloadRecord].self, from: data)) ?? []
    }

    func save(_ records: [DownloadRecord]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(records).write(to: index, options: .atomic)
    }
}
