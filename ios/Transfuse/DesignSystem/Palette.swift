import SwiftUI
import UIKit

/// Zedtel brand colours (zedtel.ca) mapped onto the Transfuse
/// layout roles. Light mode is the cream Zedtel site; dark mode is the cinematic
/// Transfuse canvas tinted with Zedtel's night green.
enum Palette {
    // MARK: Raw Zedtel tokens

    enum Zedtel {
        static let teal = Color(hex: 0x0F6B5C)
        static let tealLight = Color(hex: 0x178A76)
        static let tealBright = Color(hex: 0x2BB397)
        static let gold = Color(hex: 0xC98A12)
        static let goldText = Color(hex: 0xB8860F)
        static let goldLight = Color(hex: 0xFFD27A)
        static let red = Color(hex: 0xC9483F)
        static let cream = Color(hex: 0xFFFDF7)
        static let sand = Color(hex: 0xF6F2E8)
        static let mint = Color(hex: 0xF3FAF8)
        static let butter = Color(hex: 0xFDF7E8)
        static let ink = Color(hex: 0x1F332E)
        static let inkSoft = Color(hex: 0x33473F)
        static let muted = Color(hex: 0x5E7B73)
        static let mutedLight = Color(hex: 0x7A938E)
        static let line = Color(hex: 0xD8E6E0)
        static let lineSoft = Color(hex: 0xE6EDE9)
        static let night = Color(hex: 0x0C2B26)
        static let nightGlow = Color(hex: 0x12403A)
        static let nightDeep = Color(hex: 0x071814)
    }

    // MARK: Semantic roles

    /// App canvas. Replaces the design's `#0b0c10`.
    static var background: Color {
        ThemeSettings.shared.theme == .midnight ? Color(light: 0xFFFDF7, dark: 0x000000) : Color(light: 0xFFFDF7, dark: 0x071814)
    }
    /// Slightly raised canvas used behind grouped content.
    static var backgroundRaised: Color {
        ThemeSettings.shared.theme == .midnight ? Color(light: 0xF6F2E8, dark: 0x0A0A0A) : Color(light: 0xF6F2E8, dark: 0x0B221E)
    }
    /// Hero backdrop tones (top-left → bottom-right).
    static let heroTop = Color(light: 0xE4F0EC, dark: 0x12403A)
    static let heroBottom = Color(light: 0xF6F2E8, dark: 0x0A1D19)

    /// Cards and list groups (design: white 3.5–5%).
    static let surface = Color(light: 0xF6F2E8, dark: 0xFFFFFF, darkAlpha: 0.045)
    static let surfaceStrong = Color(light: 0xEDE7D8, dark: 0xFFFFFF, darkAlpha: 0.09)
    static let stroke = Color(light: 0xD8E6E0, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let hairline = Color(light: 0xE6EDE9, dark: 0xFFFFFF, darkAlpha: 0.06)

    static let textPrimary = Color(light: 0x1F332E, dark: 0xFFFFFF)
    static let textSecondary = Color(light: 0x5E7B73, dark: 0xFFFFFF, darkAlpha: 0.55)
    static let textTertiary = Color(light: 0x7A938E, dark: 0xFFFFFF, darkAlpha: 0.40)

    /// Progress, selection, focus. Replaces the design's indigo `oklch(0.68 0.17 264)`.
    static var accent: Color { ThemeSettings.shared.accent.color }
    /// Eyebrow labels ("CONTINUE WATCHING") and highlights: Zedtel gold.
    static let highlight = Color(light: 0xB8860F, dark: 0xFFD27A)
    /// Book progress (design: `oklch(0.72 0.11 70)`), Zedtel gold.
    static let reading = Color(light: 0xC98A12, dark: 0xE0A636)
    /// Live badge red (design: `oklch(0.63 0.2 25)`), Zedtel red.
    static let live = Color(hex: 0xC9483F)
    static let success = Color(light: 0x0F6B5C, dark: 0x5FD1B5)

    /// Filled primary button ("Play", "Resume"): ink on cream in light, white in dark.
    static var primaryButtonFill: Color { ThemeSettings.shared.accent.buttonFill }
    static let primaryButtonText = Color(light: 0xFFFDF7, dark: 0x071814)

    /// Placeholder artwork gradient (design's striped placeholders).
    static let artTop = Color(light: 0xDCEAE5, dark: 0x1F3A35)
    static let artBottom = Color(light: 0xEFE8D6, dark: 0x0F1F1C)
    static let artStripe = Color(light: 0x0F6B5C, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.04)
    static let artLabel = Color(light: 0x0F6B5C, lightAlpha: 0.35, dark: 0xFFFFFF, darkAlpha: 0.3)

    static let readerPage = Color(light: 0xFDF7E8, dark: 0x14110D)
    static let readerText = Color(light: 0x33473F, dark: 0xF5F0E8, darkAlpha: 0.9)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// A colour that follows the system light/dark appearance.
    init(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }

    /// Hue-tinted brand tile colour, like the design's `oklch(L C hue)` icon gradients.
    static func tile(hue: Double, brightness: Double = 0.62) -> Color {
        Color(hue: hue / 360, saturation: 0.55, brightness: brightness)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
