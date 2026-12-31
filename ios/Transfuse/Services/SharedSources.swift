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
            guard local != last else { return remote }
            // Changed here since the last time: this device's list wins, deletions included.
            // A PIN switched on or off elsewhere still counts, unless it was also switched here.
            return local.map { mine in
                var merged = mine
                if let theirs = remote.first(where: { $0.key == mine.key }),
                   mine.hasPIN == last.first(where: { $0.key == mine.key })?.hasPIN {
                    merged.hasPIN = theirs.hasPIN
                }
                return merged
            }
        }
        // First meeting: Diffuse's, plus any made here. The untouched starter "Me" isn't one.
        let extra = local.filter { mine in
            !remote.contains { $0.name.caseInsensitiveCompare(mine.name) == .orderedSame }
                && !(mine.name == "Me" && mine.photo == nil && !mine.isKid)
        }
        // A PIN made on this device stays on when Diffuse already knows the profile.
        let known = remote.map { theirs in
            var merged = theirs
            if local.contains(where: { $0.hasPIN && $0.name.caseInsensitiveCompare(theirs.name) == .orderedSame }) { merged.hasPIN = true }
            return merged
        }
        return known + extra
    }
}
