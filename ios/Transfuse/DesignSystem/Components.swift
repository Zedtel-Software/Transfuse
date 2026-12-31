import SwiftUI

// MARK: - Placeholder artwork

/// The design's neutral striped placeholder with a mono tag ("2:3", "ALBUM ART").
/// Artwork from a server, over the design's striped placeholder (shown while loading or when
/// there is no image).
struct RemoteArtwork: View {
    var url: URL?
    var label: String? = nil
    var cornerRadius: CGFloat = 12
    var hue: Double? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ArtPlaceholder(label: url == nil ? label : nil, cornerRadius: cornerRadius, hue: hue)
            .overlay {
                if let url {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.stroke, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

struct ArtPlaceholder: View {
    var label: String? = nil
    var cornerRadius: CGFloat = 12
    var hue: Double? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(fill)
            .overlay { Stripes().clipShape(shape) }
            .overlay(shape.strokeBorder(Palette.stroke, lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if let label {
                    Text(label)
                        .font(.mono(9))
                        .foregroundStyle(Palette.artLabel)
                        .padding(8)
                }
            }
            .accessibilityHidden(true)
    }

    private var fill: LinearGradient {
        if let hue {
            return LinearGradient(
                colors: [Color.tile(hue: hue, brightness: 0.42), Color.tile(hue: hue, brightness: 0.18)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        return LinearGradient(colors: [Palette.artTop, Palette.artBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// 135° repeating stripes, 8pt on / 8pt off.
struct Stripes: View {
    var spacing: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            let diagonal = size.width + size.height
            var x: CGFloat = -size.height
            while x < diagonal {
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x + size.height, y: size.height))
                context.stroke(path, with: .color(Palette.artStripe), lineWidth: spacing / 2)
                x += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Badges and chips

struct LiveBadge: View {
    var text = "LIVE"
    var compact = false
    @State private var pulse = false

    var body: some View {
        HStack(spacing: compact ? 5 : 6) {
            Circle()
                .fill(.white)
                .frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
                .opacity(pulse ? 0.45 : 1)
            Text(text)
                .font(.zed(compact ? 10 : 11, .bold))
                .tracking(0.5)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 8 : 10)
        .padding(.vertical, compact ? 3 : 4)
        .background(Palette.live, in: RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous))
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityLabel("Live")
    }
}

/// Media-type tag in the unified rail ("FILM", "ALBUM", "BOOK").
struct TypeChip: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.mono(9.5))
            .tracking(1)
            .foregroundStyle(Palette.highlight)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.stroke, lineWidth: 1))
    }
}

/// Format chip ("4K", "Dolby Vision").
struct FormatChip: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.zed(11, .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.textTertiary, lineWidth: 1))
    }
}

// MARK: - Progress

struct ProgressTrack: View {
    var value: Double
    var height: CGFloat = 4
    var tint: Color = Palette.accent
    var glow = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.textPrimary.opacity(0.16))
                Capsule()
                    .fill(tint)
                    .frame(width: geo.size.width * min(max(value, 0), 1))
                    .shadow(color: glow ? tint.opacity(0.7) : .clear, radius: 5)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int(value * 100)) percent"))
    }
}

/// Thin bar pinned to the bottom edge of a thumbnail.
struct ThumbnailProgress: View {
    var value: Double
    var tint: Color = Palette.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.black.opacity(0.25))
                Rectangle().fill(tint).frame(width: geo.size.width * value)
            }
        }
        .frame(height: 4)
    }
}

// MARK: - Buttons

/// Solid "Play" / "Resume" / "Watch Live" button.
struct PrimaryButton: View {
    var title: String
    var systemImage: String? = "play.fill"
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 14, weight: .bold)) }
                Text(title).font(.zed(15, .semibold))
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 12)
            .foregroundStyle(Palette.primaryButtonText)
            .background(Palette.primaryButtonFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Glass secondary button ("+ My List", "Details").
struct GlassButton: View {
    var title: String
    var systemImage: String? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.zed(15, .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .buttonStyle(.glass)
    }
}

/// Round glass icon button (player chrome, headers).
struct GlassCircleButton: View {
    var systemImage: String
    var size: CGFloat = 38
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .frame(width: size, height: size)
                // Inside the button: glass put around it can swallow the tap.
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Layout helpers

struct SectionHeader: View {
    var title: String
    var tag: String? = nil
    var tagColor: Color = Palette.textTertiary

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.zSection)
                .foregroundStyle(Palette.textPrimary)
            if let tag {
                Text(tag)
                    .font(.mono(11))
                    .tracking(1)
                    .foregroundStyle(tagColor)
            }
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Horizontal rail with a section header, matching the design's 14–18pt gutters. The optional
/// accessory sits at the header's trailing edge (a "See All" link).
struct Rail<Item: Identifiable, Cell: View, Accessory: View>: View {
    var title: String
    var tag: String?
    var items: [Item]
    var spacing: CGFloat
    /// Offers a screen with everything once there are more than the row shows.
    var seeAll: Bool
    var accessory: Accessory
    var cell: (Item) -> Cell

    /// Every card in a row is built at once, so a row stops here.
    private static var limit: Int { 24 }

    init(title: String, tag: String? = nil, items: [Item], spacing: CGFloat = 14, seeAll: Bool = false,
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder cell: @escaping (Item) -> Cell) {
        self.title = title
        self.tag = tag
        self.items = items
        self.spacing = spacing
        self.seeAll = seeAll
        self.accessory = accessory()
        self.cell = cell
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: title, tag: tag)
                accessory
                if seeAll && items.count > Self.limit {
                    NavigationLink("See All") { RailGrid(title: title, items: items, cell: cell) }
                        .font(.zed(13.5, .semibold)).foregroundStyle(Palette.highlight)
                        .accessibilityLabel("See all \(title)")
                }
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                // Not lazy: a row whose height changes as cards load can set the whole page bouncing.
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(items.prefix(Self.limit)) { cell($0) }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
    }
}

extension Rail where Accessory == EmptyView {
    init(title: String, tag: String? = nil, items: [Item], spacing: CGFloat = 14, seeAll: Bool = false, @ViewBuilder cell: @escaping (Item) -> Cell) {
        self.init(title: title, tag: tag, items: items, spacing: spacing, seeAll: seeAll, accessory: { EmptyView() }, cell: cell)
    }
}

/// Everything in a row, as a grid. For cards up to 150 points wide.
private struct RailGrid<Item: Identifiable, Cell: View>: View {
    var title: String
    var items: [Item]
    var cell: (Item) -> Cell

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], alignment: .leading, spacing: 22) {
                ForEach(items) { cell($0) }
            }
            .padding(20)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Grouped settings-style card (design: white 3.5%, 16pt radius, hairline rows).
struct GroupCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Hue-tinted letter tile for integrations ("J" Jellyfin, "M" M3U).
struct LetterTile: View {
    var letter: String
    var hue: Double
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(
                colors: [Color.tile(hue: hue, brightness: 0.68), Color.tile(hue: hue, brightness: 0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .frame(width: size, height: size)
            .overlay(Text(letter).font(.zed(size * 0.37, .heavy)).foregroundStyle(.white))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 6)
            .accessibilityHidden(true)
    }
}

/// Profile avatar with initial.
struct Avatar: View {
    var name: String
    var hue: Double = 165
    var size: CGFloat = 34
    var photo: Data? = nil

    var body: some View {
        Circle()
            .fill(LinearGradient(
                colors: [Color.tile(hue: hue, brightness: 0.55), Color.tile(hue: hue, brightness: 0.3)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .frame(width: size, height: size)
            .overlay(Text(String(name.prefix(1))).font(.zed(size * 0.42, .bold)).foregroundStyle(.white))
            .overlay {
                if let image = photo.flatMap(UIImage.init(data:)) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
                }
            }
            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .accessibilityLabel(name)
    }
}
