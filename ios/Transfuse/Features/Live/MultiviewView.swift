import SwiftUI

/// Multiview (design 17a–19a): one main feed + 4 PIPs = 5 streams. Tap a tile to promote it,
/// tap its speaker to hear it. Whether audio follows a promoted feed is a setting.
struct MultiviewView: View {
    enum Layout: String, CaseIterable, Identifiable {
        case focus = "1 + 4 (Focus)", grid = "2 × 2 Grid", sideBySide = "Side by Side"
        var id: Self { self }
        var detail: String {
            switch self {
            case .focus: "One main, four PIP"
            case .grid: "Equal feeds"
            case .sideBySide: "Up to 5 columns"
            }
        }
        var systemImage: String {
            switch self {
            case .focus: "rectangle.inset.bottomleading.filled"
            case .grid: "square.grid.2x2"
            case .sideBySide: "rectangle.split.3x1"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var mainID = "apex"
    @State private var audioID = "apex"
    @State private var layout: Layout = .focus
    @State private var showsOptions = false

    private let feeds = MockData.multiviewFeeds
    private var main: MultiviewFeed { feeds.first { $0.id == mainID } ?? feeds[0] }
    private var others: [MultiviewFeed] { feeds.filter { $0.id != mainID } }
    private var audioFeed: MultiviewFeed { feeds.first { $0.id == audioID } ?? feeds[0] }

    var body: some View {
        HStack(spacing: 0) {
            stage
            if sizeClass == .regular && showsOptions {
                MultiviewOptions(layout: $layout, audioName: audioFeed.channel)
                    .frame(width: 300)
                    .transition(.move(edge: .trailing))
            }
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden(true)
        .sheet(isPresented: Binding(get: { showsOptions && sizeClass != .regular }, set: { showsOptions = $0 })) {
            NavigationStack {
                MultiviewOptions(layout: $layout, audioName: audioFeed.channel)
                    .navigationTitle("Multiview Options")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
            .environment(\.colorScheme, .dark)
        }
    }

    private var stage: some View {
        GeometryReader { geo in
            ZStack {
                switch layout {
                case .focus:
                    tile(main, isMain: true).ignoresSafeArea()
                    VStack {
                        Spacer()
                        audioStatus.padding(.bottom, 12)
                        HStack(spacing: 14) {
                            ForEach(others) { feed in
                                tile(feed, isMain: false)
                                    .frame(height: min(168, geo.size.width / 4 * 9 / 16 + 20))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
                                    .shadow(color: .black.opacity(0.45), radius: 13, y: 10)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 22)
                    }
                case .grid:
                    let columns = geo.size.width > geo.size.height ? 3 : 2
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                        ForEach(feeds) { feed in
                            tile(feed, isMain: feed.id == mainID)
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(6)
                    .frame(maxHeight: .infinity)
                case .sideBySide:
                    let vertical = geo.size.height > geo.size.width
                    let stack = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                    stack {
                        ForEach(feeds) { feed in
                            tile(feed, isMain: feed.id == mainID)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    .padding(4)
                }
            }
            .overlay(alignment: .top) { topBar.padding(.horizontal, 24).padding(.top, 14) }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            GlassCircleButton(systemImage: "xmark", size: 40, label: "Close Multiview") { dismiss() }
            if layout == .focus {
                LiveBadge().fixedSize()
                Text(main.channel)
                    .font(.zed(14, .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
                if sizeClass == .regular {
                    Text(main.title).font(.zed(15, .semibold)).lineLimit(1).shadow(radius: 3)
                }
            }
            Spacer(minLength: 4)
            if layout == .focus {
                Button { withAnimation { audioID = mainID } } label: {
                    Label(audioID == mainID ? "Hearing this" : "Tap for audio", systemImage: "speaker.wave.2.fill")
                        .labelStyle(AdaptiveLabelStyle(iconOnly: sizeClass != .regular))
                        .font(.zed(13, .semibold))
                        .padding(.horizontal, 15).frame(height: 38)
                        .background(audioID == mainID ? Palette.accent : Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain)
            }
            GlassCircleButton(systemImage: "slider.horizontal.3", size: 40, label: "Multiview options") {
                withAnimation(.snappy) { showsOptions.toggle() }
            }
        }
        .foregroundStyle(.white)
    }

    private var audioStatus: some View {
        HStack(spacing: 9) {
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(Palette.accent)
            Text("Audio: \(Text(audioFeed.channel).bold()) · tap a tile to promote")
        }
        .font(.zed(12.5))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 15).padding(.vertical, 7)
        .background(.black.opacity(0.5), in: Capsule())
    }

    private func tile(_ feed: MultiviewFeed, isMain: Bool) -> some View {
        ZStack {
            VideoSurface(isLive: true, hue: feed.hue)
            if !isMain || layout != .focus {
                LinearGradient(colors: [.black.opacity(0.78), .clear], startPoint: .bottom, endPoint: .center)
                VStack(alignment: .leading) {
                    HStack {
                        LiveBadge(text: "LIVE", compact: true)
                        Spacer()
                        Button { withAnimation { audioID = feed.id } } label: {
                            Image(systemName: audioID == feed.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 30, height: 30)
                                .background(audioID == feed.id ? Palette.accent : Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(audioID == feed.id ? "Hearing \(feed.channel)" : "Hear \(feed.channel)")
                    }
                    Spacer()
                    Text(feed.channel).font(.zed(11, .semibold)).foregroundStyle(.white.opacity(0.65))
                    Text(feed.title).font(.zed(13, .bold)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(10)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { promote(feed) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Promote to main") { promote(feed) }
    }

    private func promote(_ feed: MultiviewFeed) {
        guard feed.id != mainID else { return }
        withAnimation(.snappy) {
            mainID = feed.id
            if model.audioFollowsMain { audioID = feed.id }
            if layout != .focus { layout = .focus }
        }
    }
}

/// Shows only the icon when space is tight.
struct AdaptiveLabelStyle: LabelStyle {
    var iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 6) { configuration.icon; configuration.title }
        }
    }
}

/// Multiview options rail (design 18a): layout presets and audio settings.
struct MultiviewOptions: View {
    @Binding var layout: MultiviewView.Layout
    var audioName: String

    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Layout", size: 10.5)
                ForEach(MultiviewView.Layout.allCases) { option in
                    Button { withAnimation(.snappy) { layout = option } } label: {
                        OptionRow(title: option.rawValue, subtitle: option.detail, selected: layout == option) {
                            Image(systemName: option.systemImage).font(.system(size: 20)).foregroundStyle(layout == option ? Palette.accent : Palette.textSecondary).frame(width: 30)
                        } trailing: { EmptyView() }
                    }
                    .buttonStyle(.plain)
                }
                Divider().padding(.vertical, 8)
                Eyebrow(text: "Audio", size: 10.5)
                VStack(alignment: .leading, spacing: 9) {
                    Text("When I promote a feed").font(.zed(13.5, .semibold)).foregroundStyle(Palette.textPrimary)
                    Text("Switch audio to the new main, or keep what you're hearing.").font(.zed(11.5)).foregroundStyle(Palette.textSecondary)
                    Picker("When I promote a feed", selection: $model.audioFollowsMain) {
                        Text("Follow main").tag(true)
                        Text("Keep current").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(13)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                HStack {
                    Text("Now hearing").font(.zed(14, .semibold)).foregroundStyle(Palette.textPrimary)
                    Spacer()
                    Text(audioName).font(.zed(13, .bold)).foregroundStyle(Palette.accent)
                }
                .padding(13)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Toggle(isOn: $model.duckOthers) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Duck others").font(.zed(14, .semibold))
                        Text("Lower non-focused feeds").font(.zed(11.5)).foregroundStyle(Palette.textSecondary)
                    }
                }
                .tint(Palette.accent)
                .padding(13)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(20)
        }
        .background(Palette.backgroundRaised)
    }
}

#Preview(traits: .landscapeLeft) {
    MultiviewView().environment(AppModel())
}
