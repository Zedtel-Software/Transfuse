import Foundation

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
    var position: TimeInterval = 0
    var positionDate: Date?
    /// Watched further here than Jellyfin has been told.
    var unsynced = false
    var added = Date()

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
