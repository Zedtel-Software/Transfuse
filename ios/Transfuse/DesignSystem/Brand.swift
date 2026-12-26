import SwiftUI

/// The Transfuse app mark: the design's rounded tile with a ring, re-coloured in Zedtel
/// teal with the gold dot borrowed from the Zedtel "t".
struct TransfuseMark: View {
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(LinearGradient(
                colors: [Palette.Zedtel.tealLight, Palette.Zedtel.teal],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .frame(width: size, height: size)
            .overlay {
                Circle()
                    .strokeBorder(Palette.Zedtel.cream, lineWidth: max(2, size * 0.085))
                    .frame(width: size * 0.38, height: size * 0.38)
            }
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(Palette.Zedtel.gold)
                    .frame(width: size * 0.16, height: size * 0.16)
                    .padding(size * 0.16)
            }
            .shadow(color: Palette.Zedtel.teal.opacity(0.4), radius: size * 0.2, y: size * 0.1)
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
                        .offset(x: fontSize / 12, y: -fontSize / 10)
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
