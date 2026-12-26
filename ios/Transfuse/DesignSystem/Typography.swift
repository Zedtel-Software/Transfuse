import SwiftUI

/// Montserrat is Zedtel's typeface; the design's SF sizes are kept, scaled with Dynamic Type.
enum ZWeight {
    case regular, medium, semibold, bold, heavy

    var postScriptName: String {
        switch self {
        case .regular: "Montserrat-Regular"
        case .medium: "Montserrat-Medium"
        case .semibold: "Montserrat-SemiBold"
        case .bold: "Montserrat-Bold"
        case .heavy: "Montserrat-ExtraBold"
        }
    }
}

extension Font {
    static func zed(_ size: CGFloat, _ weight: ZWeight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.postScriptName, size: size, relativeTo: style)
    }

    /// The design's `ui-monospace` eyebrow and tag labels.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let zLargeTitle = zed(30, .bold, relativeTo: .largeTitle)
    static let zHero = zed(42, .heavy, relativeTo: .largeTitle)
    static let zTitle = zed(24, .bold, relativeTo: .title)
    static let zTitle2 = zed(20, .bold, relativeTo: .title2)
    static let zSection = zed(17, .semibold, relativeTo: .headline)
    static let zBody = zed(15, .medium, relativeTo: .body)
    static let zCardTitle = zed(14, .semibold, relativeTo: .subheadline)
    static let zCaption = zed(12, .regular, relativeTo: .caption)
}

/// Uppercase mono label with wide tracking ("ON NOW", "ALL CHANNELS").
struct Eyebrow: View {
    var text: String
    var color: Color = Palette.textTertiary
    var size: CGFloat = 11

    var body: some View {
        Text(text.uppercased())
            .font(.mono(size))
            .tracking(2)
            .foregroundStyle(color)
    }
}
