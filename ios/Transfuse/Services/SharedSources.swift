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

/// What Diffuse is for on this device. Read once at launch, so a change needs a restart.
enum DiffuseMode: String, CaseIterable, Sendable {
    case provider, dvr, off

    var label: String {
        switch self {
        case .provider: "Everything"
        case .dvr: "DVR only"
        case .off: "Not used"
        }
    }

    /// Unless you've said: everything when nothing else is set up here.
    static func initial(saved: String?, hasOwnSources: Bool) -> DiffuseMode {
        saved.flatMap(DiffuseMode.init) ?? (hasOwnSources ? .dvr : .provider)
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
