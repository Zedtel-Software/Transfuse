import SwiftUI

/// Rounded tile with an SF Symbol, tinted (design's `oklch(... / .2)` icon squares).
struct IconTile: View {
    var systemImage: String
    var tint: Color = Palette.accent
    var size: CGFloat = 38
    var filled = false

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(filled ? AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(tint.opacity(0.18)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(tint.opacity(filled ? 0 : 0.4), lineWidth: 1))
            .frame(width: size, height: size)
            .overlay(Image(systemName: systemImage).font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(filled ? .white : tint))
            .accessibilityHidden(true)
    }
}

/// Icon + title + subtitle header used at the top of sheets.
struct SheetHeader: View {
    var systemImage: String
    var title: String
    var subtitle: String
    var tint: Color = Palette.accent

    var body: some View {
        HStack(spacing: 13) {
            IconTile(systemImage: systemImage, tint: tint, size: 46, filled: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.zed(19, .bold)).tracking(-0.4).foregroundStyle(Palette.textPrimary)
                Text(subtitle).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Selectable list row (sleep options, subtitle tracks, chapters).
struct OptionRow<Leading: View, Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    var selected = false
    var tint: Color = Palette.accent
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                if let subtitle { Text(subtitle).font(.zCaption).foregroundStyle(Palette.textSecondary) }
            }
            Spacer(minLength: 8)
            trailing
            if selected {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(tint)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(selected ? tint.opacity(0.16) : Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? tint.opacity(0.45) : Palette.stroke, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension OptionRow where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, selected: Bool = false, tint: Color = Palette.accent) {
        self.init(title: title, subtitle: subtitle, selected: selected, tint: tint, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// Pill choice (EQ presets, genres, speeds, formats).
struct ChoiceChip: View {
    var title: String
    var selected: Bool
    var tint: Color = Palette.accent
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.zed(13, .semibold))
                .lineLimit(1)
                .padding(.horizontal, 15)
                .frame(height: 34)
                .foregroundStyle(selected ? Palette.primaryButtonText : Palette.textPrimary.opacity(0.75))
                .background(selected ? Palette.primaryButtonFill : Palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? .clear : Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Animated equaliser bars (radio now-playing, design `tf-wave`).
struct Waveform: View {
    var tint: Color = Palette.highlight
    var bars = 8
    var height: CGFloat = 34

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3.5) {
                ForEach(0..<bars, id: \.self) { i in
                    let phase = sin(t * (5 + Double(i % 3)) + Double(i) * 1.3)
                    Capsule()
                        .fill(tint)
                        .frame(width: 3, height: height * (0.45 + 0.55 * abs(phase)))
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

/// Tinted outline tag ("SERIES", "FOLLOWING", "ACTIVE").
struct OutlineTag: View {
    var text: String
    var tint: Color = Palette.accent

    var body: some View {
        Text(text)
            .font(.mono(10, .bold))
            .tracking(0.8)
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tint.opacity(0.5), lineWidth: 1))
    }
}

/// Primary full-width action at the bottom of a sheet.
struct WideButton: View {
    var title: String
    var systemImage: String? = nil
    var prominent = true
    var tint: Color? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.zed(16, prominent ? .bold : .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: prominent ? 52 : 48)
            .foregroundStyle(prominent ? (tint == nil ? Palette.primaryButtonText : .white) : Palette.textSecondary)
            .background(prominent ? AnyShapeStyle(tint ?? Palette.primaryButtonFill) : AnyShapeStyle(Palette.surface), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(prominent ? .clear : Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Generic "close" toolbar button for sheets.
struct CloseToolbar: ToolbarContent {
    var action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(action: action) { Image(systemName: "xmark") }
                .accessibilityLabel("Close")
        }
    }
}
