/// Who needs a PIN, and what kids mode lets past. Kept apart from the screens so `Checks` can test it.
enum ProfileRules {
    enum Lock: Equatable {
        /// One of these profiles' PINs; `adult` when it's asked for as an adult's.
        case enter([Profile], adult: Bool)
        /// No adult has a PIN yet: this one chooses it.
        case create(Profile)
    }

    /// What has to be passed to switch from `active` to `target`; nil when nothing does.
    /// `adultVerified`: an adult's PIN was just entered to get this far.
    static func lock(switchingTo target: Profile, from active: Profile, among profiles: [Profile],
                     adultVerified: Bool = false) -> Lock? {
        if target.hasPIN { return .enter([target], adult: false) }
        if active.isKid && !target.isKid && !adultVerified { return adultLock(active: active, among: profiles) }
        // Going into kids mode: make sure there's a way of holding it.
        if target.isKid && !active.isKid && !profiles.contains(where: { !$0.isKid && $0.hasPIN }) {
            return adultLock(active: active, among: profiles)
        }
        return nil
    }

    /// An adult's PIN, or choosing one when no adult has any. nil when there is no adult at all.
    static func adultLock(active: Profile, among profiles: [Profile]) -> Lock? {
        let adults = profiles.filter { !$0.isKid }
        guard let first = adults.first else { return nil }
        let locked = adults.filter(\.hasPIN)
        if !locked.isEmpty { return .enter(locked, adult: true) }
        return .create(active.isKid ? first : active)
    }

    /// A tapped notification mustn't get past kids mode, or past a PIN not entered yet.
    static func opensNotification(active: Profile, pickerShowing: Bool) -> Bool {
        !active.isKid && !(pickerShowing && active.hasPIN)
    }
}
