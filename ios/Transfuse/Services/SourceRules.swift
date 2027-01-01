/// When media comes from Diffuse and when from your own Fallback URLs. Kept apart from the
/// connections so `Checks` can test it.
enum SourceRules {
    /// Whether there's anything to decide yet.
    static func isReady(needsPassword: Bool, hasAddress: Bool, chosenMode: String?) -> Bool {
        // Still waiting for Diffuse's password, or for an address (unless there'll be none).
        !needsPassword && (hasAddress || chosenMode == DiffuseMode.off.rawValue)
    }

    /// Once running, only "everything" changes, and only when Diffuse comes or goes.
    static func needsDecision(resolved: Bool, mode: DiffuseMode, connected: Bool, fromDiffuse: Bool) -> Bool {
        !resolved || (mode == .provider && connected != fromDiffuse)
    }

    /// Already using your own, and Diffuse still isn't answering.
    static func staysOnOwn(resolved: Bool, answered: Bool, fromDiffuse: Bool) -> Bool {
        resolved && !answered && !fromDiffuse
    }

    /// Your own sources: whatever is connected and didn't come from Diffuse.
    /// `last` is what Diffuse last provided, `kept` what was saved as yours.
    static func own(current: SharedSources, last: SharedSources, kept: SharedSources) -> SharedSources {
        func mine<T: Equatable>(_ current: T?, _ theirs: T?, _ kept: T?) -> T? {
            current == nil ? nil : current == theirs ? kept : current
        }
        var own = kept
        own.jellyfin = mine(current.jellyfin, last.jellyfin, kept.jellyfin)
        own.calibre = mine(current.calibre, last.calibre, kept.calibre)
        own.pinepods = mine(current.pinepods, last.pinepods, kept.pinepods)
        return own
    }

    struct Drop: Equatable {
        var jellyfin = false
        var calibre = false
        var pinepods = false
    }

    /// Diffuse is down: let go of what it was providing that you have no address of your own for.
    static func dropWithoutDiffuse(current: SharedSources, last: SharedSources, own: SharedSources) -> Drop {
        func theirs<T: Equatable>(_ current: T?, _ last: T?, _ own: T?) -> Bool {
            own == nil && last != nil && current == last
        }
        return Drop(jellyfin: theirs(current.jellyfin, last.jellyfin, own.jellyfin),
                    calibre: theirs(current.calibre, last.calibre, own.calibre),
                    pinepods: theirs(current.pinepods, last.pinepods, own.pinepods))
    }

    /// Whatever is connected that `chosen` doesn't have.
    static func dropNotIn(_ chosen: SharedSources, current: SharedSources) -> Drop {
        Drop(jellyfin: chosen.jellyfin == nil && current.jellyfin != nil,
             calibre: chosen.calibre == nil && current.calibre != nil,
             pinepods: chosen.pinepods == nil && current.pinepods != nil)
    }
}
