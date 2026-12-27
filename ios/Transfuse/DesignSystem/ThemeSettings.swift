import SwiftUI
import Observation

/// Appearance settings (design turns 11a–12a). Read from `Palette`, so any view that
/// uses an accent or background re-renders when the theme or colour changes.
@Observable
final class ThemeSettings {
    nonisolated(unsafe) static let shared = ThemeSettings()

    enum Theme: String, CaseIterable, Identifiable {
        case modern = "Modern"
        case retromodern = "Retromodern"
        case midnight = "Midnight OLED"

        var id: Self { self }

        var subtitle: String {
            switch self {
            case .modern: "Liquid Glass · Zedtel"
            case .retromodern: "2000s satellite · live guide & player"
            case .midnight: "True black · high contrast"
            }
        }
    }

    var theme: Theme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }

    /// The Live TV guide and player have their own look, whatever the app theme is.
    var retroGuide: Bool {
        didSet { UserDefaults.standard.set(retroGuide, forKey: "retroGuide") }
    }

    var accent: AccentSwatch {
        didSet { UserDefaults.standard.set(accent.name, forKey: "accent") }
    }

    var matchSystemAppearance: Bool {
        didSet { UserDefaults.standard.set(matchSystemAppearance, forKey: "matchSystem") }
    }

    var retroSounds: Bool {
        didSet { UserDefaults.standard.set(retroSounds, forKey: "retroSounds") }
    }

    init() {
        let defaults = UserDefaults.standard
        // Retromodern used to be an app theme: it's now the guide's.
        let saved = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .modern
        theme = saved == .retromodern ? .modern : saved
        retroGuide = defaults.object(forKey: "retroGuide") as? Bool ?? (saved == .retromodern)
        accent = AccentSwatch.all.first { $0.name == defaults.string(forKey: "accent") } ?? .zedtel
        matchSystemAppearance = defaults.object(forKey: "matchSystem") as? Bool ?? true
        retroSounds = defaults.bool(forKey: "retroSounds")
    }

    var isRetro: Bool { retroGuide }

    /// Hue used to tint the Retromodern guide; classic navy when the Zedtel default is chosen.
    var retroHue: Double { accent.isZedtel ? 255 : accent.hue }
}

/// Theme colour swatch (design 12a), with Zedtel teal first as the brand default.
struct AccentSwatch: Identifiable, Hashable {
    var name: String
    var hue: Double
    var id: String { name }

    var isZedtel: Bool { name == "Zedtel" }

    static let zedtel = AccentSwatch(name: "Zedtel", hue: 170)

    static let all: [AccentSwatch] = [
        .zedtel,
        AccentSwatch(name: "Amethyst", hue: 268), AccentSwatch(name: "Royal", hue: 235),
        AccentSwatch(name: "Azure", hue: 210), AccentSwatch(name: "Teal", hue: 185),
        AccentSwatch(name: "Emerald", hue: 145), AccentSwatch(name: "Amber", hue: 42),
        AccentSwatch(name: "Ember", hue: 22), AccentSwatch(name: "Crimson", hue: 355),
        AccentSwatch(name: "Magenta", hue: 315),
    ]

    var color: Color {
        if isZedtel { return Color(light: 0x0F6B5C, dark: 0x2BB397) }
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hue: hue / 360, saturation: 0.55, brightness: 0.85, alpha: 1)
                : UIColor(hue: hue / 360, saturation: 0.8, brightness: 0.5, alpha: 1)
        })
    }

    var buttonFill: Color {
        if isZedtel { return Color(light: 0x0F6B5C, dark: 0xFFFFFF) }
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? .white
                : UIColor(hue: hue / 360, saturation: 0.8, brightness: 0.5, alpha: 1)
        })
    }

    var swatchGradient: LinearGradient {
        LinearGradient(
            colors: [Color(hue: hue / 360, saturation: 0.55, brightness: 0.8), Color(hue: hue / 360, saturation: 0.7, brightness: 0.42)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}
