import Foundation

enum MediaKind: String, Hashable {
    case film = "FILM", live = "LIVE", album = "ALBUM", book = "BOOK", series = "SERIES", podcast = "PODCAST"
}

/// Item in the unified "Jump Back In" rail.
struct FeedItem: Identifiable, Hashable {
    let id = UUID()
    var chip: String
    var kind: MediaKind
    var title: String
    var subtitle: String
    var progress: Double?
}

struct Movie: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var year: Int
    var runtime: String
    var formats: [String]
    var synopsis: String
    /// From Jellyfin.
    var artwork: URL? = nil
    var backdrop: URL? = nil
    var jellyfinID: String? = nil

    var meta: String { ([String(year)] + formats.prefix(1)).joined(separator: " · ") }
    /// Poster caption: "2025 · 4K" for the demo, "2025 · 1h 58m" from Jellyfin.
    var caption: String {
        guard jellyfinID != nil else { return meta }
        return [year > 0 ? String(year) : nil, runtime.isEmpty ? nil : runtime].compactMap { $0 }.joined(separator: " · ")
    }
}

struct ContinueItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var progress: Double
    /// From Jellyfin.
    var artwork: URL? = nil
    var jellyfinID: String? = nil
}

struct Programme: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var time: String
    /// Relative width in the EPG grid (design's `w`).
    var weight: Double
    var isLive = false
    /// From a Diffuse server guide.
    var serverID: String? = nil
    var start: Date? = nil
    var stop: Date? = nil
    var subtitle: String? = nil
    var synopsis: String? = nil
    var category: String? = nil
    /// The guide's picture for it.
    var artwork: URL? = nil
}

struct Channel: Identifiable, Hashable {
    /// The same from one guide refresh to the next, so what's on screen isn't rebuilt.
    var id: String { serverID ?? "\(number)-\(name)-\(streamURL?.absoluteString ?? "")" }
    var number: String
    /// Made from your own library (ErsatzTV or built in Diffuse).
    var fromLibrary = false
    var name: String
    var category: String
    var programmes: [Programme]
    /// Fraction of the current programme already aired.
    var progress: Double
    var remaining: String
    /// Set for channels on a connected Diffuse.
    var serverID: String? = nil
    var logo: URL? = nil
    /// Set for channels from an IPTV playlist, which play directly.
    var streamURL: URL? = nil
    /// Days of the provider's archive that can be played (0 = none).
    var catchupDays = 0

    var now: Programme? { programmes.first(where: \.isLive) ?? programmes.first }
    /// The next programme after the one on now.
    var next: Programme? {
        guard let now, let index = programmes.firstIndex(of: now), index + 1 < programmes.count else { return nil }
        return programmes[index + 1]
    }
}

struct Album: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var artist: String
    var hue: Double
    /// From Jellyfin.
    var artwork: URL? = nil
    var jellyfinID: String? = nil
}

struct Track: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    /// From Jellyfin.
    var artwork: URL? = nil
    var jellyfinID: String? = nil
}

struct RadioStation: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var detail: String
    var nowPlaying: String
    var listeners: String
    var hue: Double
}

struct Integration: Identifiable, Hashable {
    enum Action: Hashable { case connected, connect, chooseFile }

    let id = UUID()
    var name: String
    var detail: String
    var letter: String
    var hue: Double
    var action: Action
    var actionTitle: String
}

struct IntegrationGroup: Identifiable, Hashable {
    let id = UUID()
    var label: String
    var rows: [Integration]
}

struct SleepOption: Identifiable, Hashable {
    var label: String
    /// `nil` means "End of episode".
    var minutes: Int?
    var id: String { label }
}

/// Something the video player can show.
struct SavedSubtitle: Hashable {
    var label: String
    var file: URL
    var isDefault = false
}

struct PlayableVideo: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var isLive = false
    var duration: TimeInterval
    var position: TimeInterval
    /// Chapter marks as fractions of the duration.
    var chapterMarks: [Double] = []
    /// Real chapters (Jellyfin); empty uses the design's sample list for placeholder video.
    var chapters: [Chapter] = []
    /// Thumbnails for scrubbing (Jellyfin trickplay).
    var trickplay: Trickplay? = nil
    var upNext: String? = nil
    /// Jellyfin: the next episode (played when this one ends) and its artwork.
    var upNextID: String? = nil
    var upNextArtwork: URL? = nil
    /// Intro / commercial / outro ranges for Smart Skip (fractions of the duration).
    var segments: [SkipSegment] = []
    /// Live only: wall-clock start of the programme ("8:00") for Time Warp.
    var programmeStart: String? = nil
    /// A real stream (Diffuse HLS). `nil` shows the design's placeholder video.
    var url: URL? = nil
    /// Still recording: the timeline keeps growing.
    var isGrowing = false
    /// Live TV through a Diffuse server: the player keeps the session alive and leaves it on close.
    var liveSession: ServerLiveSession? = nil
    /// `Channel.key` of the live channel playing, for channel up and down.
    var channelKey: String? = nil
    /// Time Warped from a channel into the library file: there's a way back, taken at the end too.
    var followsChannel = false
    /// From Jellyfin: the player reports start, progress and stop so Continue Watching stays current.
    var jellyfin: JellyfinStream? = nil
    /// A DVR recording's id: your place in it is kept on this device.
    var recordingID: String? = nil
    /// Playing a download: your place is kept with it and sent to Jellyfin when it can be.
    var downloadID: String? = nil
    /// The subtitles saved with a download.
    var savedSubtitles: [SavedSubtitle] = []
    /// What it is (movie or episode ids), for Trakt scrobbling and OpenSubtitles.
    var identity: MediaIdentity? = nil
}

/// Where you stopped in each DVR recording, per profile. Diffuse doesn't keep this, so it
/// stays on this device.
enum RecordingPlaces {
    private static let key = "recordingPlaces"

    private static var all: [String: Double] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    }

    /// `profile` is the profile's key; places saved before were filed under its `name`.
    static func position(_ id: String, profile: String, name: String) -> TimeInterval {
        all["\(profile)|\(id)"] ?? all["\(name)|\(id)"] ?? 0
    }

    /// Barely started or (once it has finished recording) all but over counts as no place.
    static func save(_ id: String, profile: String, name: String, position: TimeInterval, duration: TimeInterval, isGrowing: Bool) {
        var places = all
        places["\(name)|\(id)"] = nil
        let done = !isGrowing && duration > 1 && position > duration * 0.95
        places["\(profile)|\(id)"] = position < 30 || done ? nil : position
        UserDefaults.standard.set(places, forKey: key)
    }
}

/// A movie or episode as other services know it: IMDb, TMDb and TheTVDB ids (the episode's
/// own for episodes), plus the show's ids and numbers when they're known.
struct MediaIdentity: Hashable, Sendable {
    var isEpisode: Bool
    /// The movie's title, or the show's.
    var title: String
    var episodeTitle: String? = nil
    var year: Int? = nil
    var imdb: String? = nil
    var tmdb: Int? = nil
    var tvdb: Int? = nil
    var showIMDb: String? = nil
    var showTMDb: Int? = nil
    var showTVDB: Int? = nil
    var season: Int? = nil
    var episode: Int? = nil
}

/// Scrub thumbnails: tile sheets of `columns` × `rows` stills, one every `interval` seconds
/// (Jellyfin trickplay).
struct Trickplay: Hashable, Sendable {
    var width: Int
    var height: Int
    var columns: Int
    var rows: Int
    var count: Int
    var interval: TimeInterval
    /// Tile sheet URLs in order.
    var sheets: [URL]

    struct Tile: Hashable {
        var sheet: URL
        var column: Int
        var row: Int
    }

    /// The still nearest before `time`.
    func tile(at time: TimeInterval) -> Tile? {
        guard count > 0, interval > 0, columns > 0, rows > 0 else { return nil }
        let index = min(max(Int(time / interval), 0), count - 1)
        let perSheet = columns * rows
        guard sheets.indices.contains(index / perSheet) else { return nil }
        let cell = index % perSheet
        return Tile(sheet: sheets[index / perSheet], column: cell % columns, row: cell / columns)
    }
}

struct SkipSegment: Hashable {
    enum Kind: String, CaseIterable, Hashable {
        case intro = "Intro", commercial = "Ads", outro = "Outro"
    }
    var kind: Kind
    var start: Double
    var end: Double

    func contains(_ fraction: Double) -> Bool { fraction >= start && fraction < end }
}
