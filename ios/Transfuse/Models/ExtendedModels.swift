import Foundation

// MARK: - DVR

struct Recording: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var date: String
    var duration: String
    var progress: Double
    var badge: String
    var hue: Double
    var sizeGB: Double
    /// Set for recordings on a connected Transfuse Server.
    var serverID: String? = nil
    /// Series or episode artwork (TheTVDB).
    var artwork: URL? = nil
}

struct ScheduledRecording: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var channel: String
    var when: String
    var isSeries: Bool
}

struct ConflictItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var channel: String
    var time: String
    var keep: Bool
}

struct StorageItem: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var count: String
    var size: String
}

struct DVRProvider: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var detail: String
    var letter: String
    var hue: Double
    var needsSignIn: Bool
}

// MARK: - Live

struct ChannelHub: Identifiable, Hashable {
    struct Feed: Identifiable, Hashable {
        let id = UUID()
        var title: String, now: String, detail: String, tag: String
        var progress: Double
    }
    struct Show: Identifiable, Hashable {
        let id = UUID()
        var title: String, meta: String, kind: String
        var progress: Double
    }

    let id = UUID()
    var name: String
    var blurb: String
    var hue: Double
    var feeds: [Feed]
    var shows: [Show]
    var stations: [RadioStation]
}

struct CastMember: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var role: String
    var hue: Double
}

struct Episode: Identifiable, Hashable {
    let id = UUID()
    var number: Int
    var title: String
    var duration: String
    var isLive: Bool
}

struct Suggestion: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var offer: String
    var owned: Bool
    var hue: Double
}

struct LineupChannel: Identifiable, Hashable {
    let id = UUID()
    var number: String
    var name: String
    var category: String
    var source: String
    var hue: Double
    var isFavorite: Bool
}

struct MultiviewFeed: Identifiable, Hashable {
    var id: String
    var title: String
    var channel: String
    var hue: Double
}

// MARK: - Audio

struct Chapter: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var time: String
    var fraction: Double = 0
    /// A still from the chapter (Jellyfin, when chapter image extraction is on).
    var artwork: URL? = nil
}

struct TranscriptLine: Identifiable, Hashable {
    let id = UUID()
    var speaker: String
    var text: String
    var time: String
}

struct LyricLine: Identifiable, Hashable {
    let id = UUID()
    var text: String
}

struct TourDate: Identifiable, Hashable {
    enum Status: String { case tickets = "Tickets", low = "Low stock", soldOut = "Sold out" }
    let id = UUID()
    var day: String, month: String, city: String, venue: String
    var status: Status
}

struct PlaylistTrack: Identifiable, Hashable {
    let id = UUID()
    var number: Int
    var title: String
    var artist: String
    var duration: String
    var reason: String = ""
}

struct Playlist: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var count: Int
    var hue: Double
}

struct Mix: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var hue: Double
}

struct LyricResult: Identifiable, Hashable {
    let id = UUID()
    var title: String, artist: String, before: String, hit: String, after: String
}

struct EQPreset: Identifiable, Hashable {
    var name: String
    var bands: [Double]
    var id: String { name }
}

struct PlayedTrack: Identifiable, Hashable {
    let id = UUID()
    var title: String, artist: String, time: String
}

struct ScheduleSlot: Identifiable, Hashable {
    let id = UUID()
    var title: String, when: String
    var onAir: Bool
}

// MARK: - Books / subtitles / devices / profiles

struct StoreBook: Identifiable, Hashable {
    let id = UUID()
    var title: String, author: String
    var isNew: Bool
    var hue: Double
}

struct SubtitleTrack: Identifiable, Hashable {
    let id = UUID()
    var language: String
    var detail: String
}

struct OnlineSubtitle: Identifiable, Hashable {
    let id = UUID()
    var language: String, uploader: String, downloads: String, sync: String
}

struct Device: Identifiable, Hashable {
    enum Kind { case remote, controller, earbuds, headphones }
    let id = UUID()
    var name: String
    var kindLabel: String
    var kind: Kind
    var battery: Double
    var charging: Bool
}

struct Profile: Identifiable, Hashable {
    var name: String
    var role: String
    var hue: Double
    var isKid: Bool
    var hasPIN: Bool
    var id: String { name }
}

struct KidsShow: Identifiable, Hashable {
    let id = UUID()
    var title: String, subtitle: String, emoji: String
    var progress: Double
    var hue: Double
}

struct RetroRow: Identifiable, Hashable {
    struct Cell: Identifiable, Hashable {
        let id = UUID()
        var title: String
        var weight: Double
    }
    let id = UUID()
    var number: String
    var callSign: String
    var programmes: [Cell]
    var isSelected = false
}

struct FavoriteChannel: Identifiable, Hashable {
    var number: String
    var name: String
    var category: String
    var hue: Double
    var id: String { number }
}
