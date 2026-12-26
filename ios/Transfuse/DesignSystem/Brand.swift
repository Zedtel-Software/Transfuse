import SwiftUI

/// The Transfuse app mark: a cream ring and a gold dot on a night-green tile, as on the
/// Zedtel Software site. Proportions come from its 512-point drawing.
struct TransfuseMark: View {
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(Color(red: 12 / 255, green: 43 / 255, blue: 38 / 255))
            .frame(width: size, height: size)
            .overlay {
                Circle()
                    .strokeBorder(Color(red: 1, green: 253 / 255, blue: 247 / 255), lineWidth: size * 0.129)
                    .frame(width: size * 0.605, height: size * 0.605)
                    .position(x: size * 0.4375, y: size * 0.531)
            }
            .overlay {
                Circle()
                    .fill(Color(red: 233 / 255, green: 171 / 255, blue: 53 / 255))
                    .frame(width: size * 0.18, height: size * 0.18)
                    .position(x: size * 0.75, y: size * 0.219)
            }
            .accessibilityHidden(true)
    }
}

/// Zedtel wordmark: lowercase "zedtel" in teal with a gold "t" and its dot (logo 6B).
struct ZedtelLogo: View {
    var fontSize: CGFloat = 15
    var color: Color = Palette.accent
    var accent: Color = Palette.Zedtel.gold

    var body: some View {
        HStack(spacing: 0) {
            Text("zed").foregroundStyle(color)
            Text("t")
                .foregroundStyle(accent)
                .overlay(alignment: .topLeading) {
                    Circle()
                        .fill(accent)
                        .frame(width: max(2, fontSize / 6), height: max(2, fontSize / 6))
                        // 0.178 em is the middle of the stem of the "t" in Montserrat 800.
                        .offset(x: fontSize * 0.178 - max(2, fontSize / 6) / 2, y: -fontSize / 10)
                }
            Text("el").foregroundStyle(color)
        }
        .font(.custom(ZWeight.heavy.postScriptName, size: fontSize))
        .tracking(-fontSize / 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Zedtel")
    }
}

/// "Transfuse by zedtel" lockup used in sidebars and headers.
struct TransfuseWordmark: View {
    var markSize: CGFloat = 30
    var showsByline = true

    var body: some View {
        HStack(spacing: 11) {
            TransfuseMark(size: markSize)
            VStack(alignment: .leading, spacing: 1) {
                Text("Transfuse")
                    .font(.zed(markSize * 0.63, .heavy))
                    .tracking(-0.4)
                    .foregroundStyle(Palette.textPrimary)
                if showsByline {
                    HStack(spacing: 4) {
                        Text("by")
                            .font(.zed(markSize * 0.36, .medium))
                            .foregroundStyle(Palette.textTertiary)
                        ZedtelLogo(fontSize: markSize * 0.4)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Transfuse by Zedtel")
    }
}

#Preview {
    VStack(spacing: 24) {
        TransfuseWordmark()
        TransfuseWordmark(markSize: 44)
        ZedtelLogo(fontSize: 36)
    }
    .padding()
    .background(Palette.background)
}
