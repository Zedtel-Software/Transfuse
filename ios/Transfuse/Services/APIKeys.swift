import Foundation

/// The app's credentials for third-party services ("key slots"). A build gets them from
/// `Config/Secrets.xcconfig` (copied into Info.plist); a key entered in Settings › API Keys
/// (kept in the Keychain) wins over the built-in one. On Linux (ios/Checks) the environment
/// variable stands in for Info.plist.
enum APIKeySlot: String, CaseIterable, Identifiable, Sendable {
    case traktClientID, traktClientSecret
    case tvdbAPIKey, tvdbPIN
    case openSubtitlesAPIKey

    var id: String { rawValue }

    /// The Info.plist key (and the xcconfig / environment variable, in capitals).
    var infoKey: String {
        switch self {
        case .traktClientID: "TraktClientID"
        case .traktClientSecret: "TraktClientSecret"
        case .tvdbAPIKey: "TVDBAPIKey"
        case .tvdbPIN: "TVDBSubscriberPIN"
        case .openSubtitlesAPIKey: "OpenSubtitlesAPIKey"
        }
    }

    var environmentKey: String {
        switch self {
        case .traktClientID: "TRAKT_CLIENT_ID"
        case .traktClientSecret: "TRAKT_CLIENT_SECRET"
        case .tvdbAPIKey: "TVDB_API_KEY"
        case .tvdbPIN: "TVDB_PIN"
        case .openSubtitlesAPIKey: "OPENSUBTITLES_API_KEY"
        }
    }

    var service: String {
        switch self {
        case .traktClientID, .traktClientSecret: "Trakt"
        case .tvdbAPIKey, .tvdbPIN: "TheTVDB"
        case .openSubtitlesAPIKey: "OpenSubtitles"
        }
    }

    var label: String {
        switch self {
        case .traktClientID: "Client ID"
        case .traktClientSecret: "Client Secret"
        case .tvdbAPIKey: "API Key"
        case .tvdbPIN: "Subscriber PIN"
        case .openSubtitlesAPIKey: "API Key"
        }
    }

    /// Where to get it.
    var help: String {
        switch self {
        case .traktClientID, .traktClientSecret: "trakt.tv › Settings › Your API Apps › New Application (redirect URI urn:ietf:wg:oauth:2.0:oob)"
        case .tvdbAPIKey: "thetvdb.com › Dashboard › API Keys"
        case .tvdbPIN: "Only for user-supported keys: the PIN from your TheTVDB subscription"
        case .openSubtitlesAPIKey: "opensubtitles.com › Profile › API Consumers › New Consumer"
        }
    }

    var isSecret: Bool { self != .traktClientID }
    var isOptional: Bool { self == .tvdbPIN }
}

enum APIKeys {
    private static func account(_ slot: APIKeySlot) -> String { "apikey:" + slot.rawValue }

    /// The key to use: Settings, else the build's, else (Linux checks) the environment.
    static func value(_ slot: APIKeySlot, bundle: Bundle = .main) -> String? {
        if let entered = Keychain.read(account: account(slot)), !entered.isEmpty { return entered }
        return builtIn(slot, bundle: bundle)
    }

    /// The key the build came with, if any. Unset xcconfig values arrive empty, or as the
    /// literal "$(NAME)" when the variable was never defined.
    static func builtIn(_ slot: APIKeySlot, bundle: Bundle = .main) -> String? {
        if let plist = bundle.object(forInfoDictionaryKey: slot.infoKey) as? String {
            let trimmed = plist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !trimmed.hasPrefix("$(") { return trimmed }
        }
        if let env = ProcessInfo.processInfo.environment[slot.environmentKey], !env.isEmpty { return env }
        return nil
    }

    /// Whether the key in use was entered in Settings.
    static func isEntered(_ slot: APIKeySlot) -> Bool {
        !(Keychain.read(account: account(slot)) ?? "").isEmpty
    }

    /// Saves a key from Settings; nil or "" goes back to the built-in one.
    static func set(_ value: String?, for slot: APIKeySlot) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            Keychain.delete(account: account(slot))
        } else {
            Keychain.save(trimmed, account: account(slot))
        }
    }

    static var hasTrakt: Bool { value(.traktClientID) != nil && value(.traktClientSecret) != nil }
    static var hasTVDB: Bool { value(.tvdbAPIKey) != nil }
    static var hasOpenSubtitles: Bool { value(.openSubtitlesAPIKey) != nil }
}
