import Foundation

/// Everything you connected, as Diffuse keeps it for your other devices.
struct SharedSources: Codable, Sendable, Equatable {
    struct Jellyfin: Codable, Sendable, Equatable { var url: String; var user: String; var userID: String; var token: String }
    struct Calibre: Codable, Sendable, Equatable { var url: String; var user: String; var password: String }
    struct PinePods: Codable, Sendable, Equatable { var url: String; var key: String }
    struct IPTV: Codable, Sendable, Equatable { var playlist: String; var guide: String }

    var jellyfin: Jellyfin?
    var calibre: Calibre?
    var pinepods: PinePods?
    var iptv: IPTV?
    var radio: [WebRadioStation]?
}

/// Which wins when both this device and Diffuse have a source.
enum SourcePreference: String, CaseIterable, Sendable {
    case mine, diffuse, off

    var label: String {
        switch self {
        case .mine: "My addresses first, then Diffuse"
        case .diffuse: "Diffuse first, then my addresses"
        case .off: "Only my addresses"
        }
    }

    /// `own` is what was typed in here, `theirs` what Diffuse last handed out.
    func pick<T>(own: T?, theirs: T?, ownUp: Bool, diffuseUp: Bool) -> T? {
        switch self {
        case .off: own
        case .mine: own != nil && ownUp ? own : theirs ?? own
        case .diffuse: diffuseUp && theirs != nil ? theirs : own ?? theirs
        }
    }
}

/// Settles the profiles here against Diffuse's, given what both last agreed on.
enum ProfileSync {
    static func merge(local: [Profile], remote: [Profile], last: [Profile]?) -> [Profile] {
        if remote.isEmpty { return local }
        if let last {
            // Changed here since the last time: this device's list wins, deletions included.
            return local != last ? local : remote
        }
        // First meeting: Diffuse's, plus any made here. The untouched starter "Me" isn't one.
        let extra = local.filter { mine in
            !remote.contains { $0.name.caseInsensitiveCompare(mine.name) == .orderedSame }
                && !(mine.name == "Me" && mine.photo == nil && !mine.isKid)
        }
        return remote + extra
    }
}
