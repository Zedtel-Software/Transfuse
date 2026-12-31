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
    /// Set for recordings on a connected Diffuse.
    var serverID: String? = nil
    /// Series or episode artwork (TheTVDB).
    var artwork: URL? = nil
}

// MARK: - Live

struct Episode: Identifiable, Hashable {
    let id = UUID()
    var number: Int
    var title: String
    var duration: String
    var isLive: Bool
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

struct SavedPreset: Codable, Hashable, Identifiable {
    var name: String
    var bands: [Double]
    var id: String { name }
}

struct EQPreset: Identifiable, Hashable {
    var name: String
    var bands: [Double]
    var id: String { name }
}

// MARK: - Books / subtitles / devices / profiles

struct Device: Identifiable, Hashable {
    enum Kind { case device, remote, controller, earbuds, headphones }
    let id = UUID()
    var name: String
    var kindLabel: String
    var kind: Kind
    var battery: Double
    var charging: Bool
}

struct Profile: Identifiable, Hashable, Codable {
    var name: String
    var role: String
    var hue: Double
    var isKid: Bool
    var hasPIN: Bool
    /// A small JPEG; the initial is shown without one.
    var photo: Data? = nil
    /// The name the Diffuse server files this profile's recordings under, once renamed.
    var serverName: String? = nil
    var id: String { name }
    /// What its PIN and DVR places are filed under: a rename keeps it.
    var key: String { (serverName ?? name).lowercased() }
}

struct FavoriteChannel: Identifiable, Hashable, Codable {
    /// `Channel.key`, which survives guide refreshes.
    var key: String
    var number: String
    var name: String
    var category: String
    var id: String { key }
}
