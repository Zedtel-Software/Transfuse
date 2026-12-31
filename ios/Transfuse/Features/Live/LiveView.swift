import AVFoundation
import SwiftUI

/// Live TV. iPhone: design 1a "Live TV Guide" list. iPad: hero + now/next EPG grid (design 1a tvOS guide).
struct LiveView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            Group {
                if !model.hasLiveTV {
                    ContentUnavailableView("No Live TV yet", systemImage: "tv",
                                           description: Text("Add an M3U playlist and XMLTV guide, or connect a Diffuse server, in Settings under Sources & Integrations."))
                } else if ThemeSettings.shared.isRetro {
                    RetroGuideView()
                } else if sizeClass == .regular {
                    LiveGuideGrid()
                } else {
                    LiveList()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { LiveMenu() }
            }
            .tabChrome()
            .liveDestinations()
            .task { await model.keepChannelsWarm() }
        }
    }
}

/// Live tab menu: DVR, Multiview, lineup, favorites and the remote.
struct LiveMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            NavigationLink(value: LiveRoute.dvr) { Label("DVR Recordings", systemImage: "record.circle") }
            if UIDevice.current.userInterfaceIdiom != .phone {
                Button { model.showsMultiview = true } label: { Label("Multiview", systemImage: "rectangle.split.2x2") }
            }
            Button { model.showsRemote = true } label: { Label("Remote for Other Players", systemImage: "appletvremote.gen4") }
            NavigationLink(value: LiveRoute.lineup) { Label("Channel Lineup", systemImage: "list.number") }
            NavigationLink(value: LiveRoute.favorites) { Label("Manage Favorites", systemImage: "star") }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Live TV menu")
    }
}

extension View {
    /// Destinations reachable from Live TV (and from Home / Search links into it).
    func liveDestinations() -> some View {
        navigationDestination(for: LiveRoute.self) { route in
            switch route {
            case .program(let channel): ProgramInfoView(channel: channel)
            case .lineup: ChannelLineupView()
            case .favorites: ManageFavoritesView()
            case .dvr: DVRView()
            }
        }
        .navigationDestination(for: AudioRoute.self) { AudioDestination(route: $0) }
        .navigationDestination(for: PodcastRoute.self) { PodcastDestination(route: $0) }
    }
}

// MARK: - iPhone

private struct LiveList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow(text: "On Now", color: Palette.highlight)
                    Text("Live TV").font(.zLargeTitle).tracking(-0.6).foregroundStyle(Palette.textPrimary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                if let featured = model.featuredChannel {
                    Button { model.watchLive(featured) } label: { featuredCard(featured) }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 20)
                        .padding(.top, 6)
                        .padding(.bottom, 20)

                    HStack(spacing: 10) {
                        NavigationLink(value: LiveRoute.program(featured)) {
                            ShelfChip(title: "Program Info", systemImage: "info.circle")
                        }
                        NavigationLink(value: LiveRoute.dvr) {
                            ShelfChip(title: "DVR", systemImage: "record.circle")
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }

                Eyebrow(text: "All Channels").padding(.horizontal, 20).padding(.bottom, 12)

                LazyVStack(spacing: 0) {
                    ForEach(model.liveChannels.dropFirst()) { channel in
                        Button { model.watchLive(channel) } label: { ChannelRow(channel: channel) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            // The screen's width, not the widest row loaded so far: that shifted the page about.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 32)
        }
    }

    private func featuredCard(_ channel: Channel) -> some View {
        Group {
            if channel.streamURL != nil || channel.serverID != nil {
                GuidePreview(channel: channel).allowsHitTesting(false).aspectRatio(16 / 9, contentMode: .fit)
            } else {
                ArtPlaceholder(cornerRadius: 18).frame(height: 180)
            }
        }
            .overlay {
                LinearGradient(
                    stops: [.init(color: Palette.background.opacity(0.9), location: 0.08), .init(color: .clear, location: 0.7)],
                    startPoint: .bottom, endPoint: .top
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .overlay(alignment: .topLeading) { LiveBadge().padding(12) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.label).font(.zed(12, .semibold)).foregroundStyle(Palette.textSecondary)
                    Text(channel.now?.title ?? "").font(.zTitle2).tracking(-0.4).foregroundStyle(Palette.textPrimary)
                    ProgressTrack(value: channel.progress).padding(.top, 8)
                }
                .padding(14)
            }
            .accessibilityElement(children: .combine)
    }
}

struct ChannelRow: View {
    var channel: Channel

    var body: some View {
        HStack(spacing: 13) {
            ChannelTile(channel: channel, size: 50)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(channel.name).font(.zed(14, .semibold)).foregroundStyle(Palette.textPrimary)
                    ChannelKindIcon(channel: channel).foregroundStyle(Palette.textTertiary)
                }
                Text(channel.now?.title ?? "").font(.zed(13)).lineLimit(1).foregroundStyle(Palette.textPrimary.opacity(0.85))
                ProgressTrack(value: channel.progress, height: 3).frame(maxWidth: 200).padding(.top, 5)
            }
            Spacer(minLength: 8)
            Text(channel.remaining).font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Watch live")
    }
}

/// Which kind of channel this is: Diffuse's mark for one from your library, else an aerial.
struct ChannelKindIcon: View {
    var channel: Channel
    var size: CGFloat = 13

    var body: some View {
        if channel.fromLibrary {
            DiffuseMark().frame(width: size, height: size).accessibilityLabel("Diffuse channel")
        } else {
            Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: size * 0.8)).accessibilityLabel("Stream")
        }
    }
}

/// The Diffuse logo (its diffuse.svg, drawn on a 512 square), sharp at any size.
struct DiffuseMark: View {
    var body: some View {
        Canvas { context, area in
            let u = min(area.width, area.height) / 512
            context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 512 * u, height: 512 * u), cornerRadius: 104 * u),
                         with: .color(Color(hex: 0x0C2B26)))
            let center = CGPoint(x: 256 * u, y: 256 * u)
            for start in [-68.0, 52, 172] {
                var arc = Path()
                arc.addArc(center: center, radius: 150 * u, startAngle: .degrees(start), endAngle: .degrees(start + 76), clockwise: false)
                context.stroke(arc, with: .color(Color(hex: 0xFFFDF7)), style: StrokeStyle(lineWidth: 66 * u, lineCap: .round))
            }
            context.fill(Path(ellipseIn: CGRect(x: 204 * u, y: 204 * u, width: 104 * u, height: 104 * u)), with: .color(Color(hex: 0xE9AB35)))
        }
    }
}

struct ChannelTile: View {
    var channel: Channel
    var size: CGFloat = 52

    var body: some View {
        ArtPlaceholder(cornerRadius: size * 0.22)
            .frame(width: size, height: size)
            .overlay {
                if let logo = channel.logo {
                    CachedImage(url: logo) { image in
                        image.resizable().scaledToFit().padding(size * 0.14)
                    } placeholder: {
                        caption
                    }
                } else {
                    caption
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }

    private var caption: some View {
        Text(channel.number.isEmpty ? channel.initials : channel.number).font(.mono(10)).foregroundStyle(Palette.textTertiary)
    }
}

extension Channel {
    /// Stable across guide rebuilds (unlike `id`).
    var key: String { serverID ?? "\(number)-\(name)" }
    /// "02 · Apex One", or just the name when the playlist has no numbers.
    var label: String { number.isEmpty ? name : "\(number) · \(name)" }
    var initials: String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }
}

// MARK: - iPad

private struct LiveGuideGrid: View {
    @Environment(AppModel.self) private var model
    @State private var focused: String?

    private let channelColumn: CGFloat = 210
    @State private var heroWidth: CGFloat = 0

    /// Beside the text where there's room, smaller on a phone held sideways. 0: none.
    private var previewWidth: CGFloat {
        heroWidth < 600 ? 0 : min(max(heroWidth - 660, heroWidth * 0.36), 560)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let channel = model.liveChannels.first(where: { $0.key == focused }) ?? model.featuredChannel {
                    hero(channel)
                }
                timeline
                ForEach(model.liveChannels) { channel in
                    guideRow(channel)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func hero(_ channel: Channel) -> some View {
        HeroBackdrop(height: 400) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    LiveBadge()
                    Text(channel.number.isEmpty ? channel.name : "\(channel.number)  \(channel.name)").font(.zed(15, .semibold)).foregroundStyle(Palette.textSecondary)
                    Text("\(channel.category) · \(channel.now?.time ?? "")").font(.zed(14)).foregroundStyle(Palette.textTertiary)
                }
                .padding(.bottom, 16)
                Text(channel.now?.title ?? "").font(.zed(42, .bold)).tracking(-1.2).foregroundStyle(Palette.textPrimary).padding(.bottom, 12)
                if let synopsis = channel.now?.synopsis {
                    Text(synopsis)
                        .lineLimit(3)
                        .font(.zed(16)).lineSpacing(4).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: 520, alignment: .leading).padding(.bottom, 20)
                }
                HStack(spacing: 12) {
                    Text(elapsed(channel)).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    ProgressTrack(value: channel.progress, height: 5, glow: true)
                    Text("\(channel.remaining) left").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: 460)
                .padding(.bottom, 22)
                HStack(spacing: 12) {
                    PrimaryButton(title: "Watch Live") { model.watchLive(channel) }
                    NavigationLink(value: LiveRoute.program(channel)) {
                        Text("Program Info").font(.zed(15, .semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: previewWidth > 0 ? min(640, heroWidth - previewWidth - 24) : 640, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heroWidth = $0 }
        .overlay(alignment: .trailing) {
            if previewWidth > 0 {
                GuidePreview(channel: channel)
                    .frame(width: previewWidth, height: previewWidth * 9 / 16)
                    .padding(.trailing, 24)
            }
        }
    }

    private var timeline: some View {
        HStack(spacing: 0) {
            Eyebrow(text: "Now & Next").frame(width: channelColumn, alignment: .leading)
            HStack(spacing: 0) {
                ForEach(Array(model.guideTimes.enumerated()), id: \.offset) { index, time in
                    HStack(spacing: 6) {
                        if index == 0 { Circle().fill(Palette.accent).frame(width: 6, height: 6) }
                        Text(time).font(.zed(13, index == 0 ? .semibold : .regular))
                            .foregroundStyle(index == 0 ? Palette.highlight : Palette.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 34)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// How long the current programme has been on.
    private func elapsed(_ channel: Channel) -> String {
        guard let start = channel.now?.start else { return "" }
        return DVRFormat.duration(Date().timeIntervalSince(start))
    }

    private func guideRow(_ channel: Channel) -> some View {
        let isFocused = channel.key == (focused ?? model.featuredChannel?.key)
        return HStack(alignment: .center, spacing: 0) {
            HStack(spacing: 12) {
                ChannelTile(channel: channel)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name).font(.zed(15, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                    Text(channel.category).font(.zCaption).foregroundStyle(Palette.textTertiary)
                }
            }
            .frame(width: channelColumn, alignment: .leading)

            GeometryReader { geo in
                let total = channel.programmes.reduce(0) { $0 + $1.weight }
                let gaps = CGFloat(channel.programmes.count - 1) * 5
                HStack(spacing: 5) {
                    ForEach(channel.programmes) { programme in
                        ProgrammeBlock(programme: programme)
                            .frame(width: max(0, (geo.size.width - gaps) * programme.weight / total))
                            .onTapGesture {
                                if programme.isLive { model.watchLive(channel) } else { focused = channel.key }
                            }
                    }
                }
            }
        }
        .frame(height: 54)
        .padding(.vertical, 6)
        .padding(.horizontal, 34)
        .background {
            if isFocused {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.surface)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.textPrimary.opacity(0.85), lineWidth: 2))
                    .padding(.horizontal, 30)
                    .padding(.vertical, 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { focused = channel.key } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}

/// The highlighted channel, playing muted. Tap to watch. A Diffuse channel takes a tuner while
/// it shows, and watching it then starts sooner.
struct GuidePreview: View {
    var channel: Channel
    @Environment(AppModel.self) private var model
    @State private var player: AVPlayer?
    @State private var visible = false

    /// nil stops the preview: off screen, or the full player is open.
    private var wanted: String? {
        visible && model.playingVideo == nil && !model.showsMultiview && previewable ? channel.key : nil
    }
    private var previewable: Bool { channel.streamURL != nil || (channel.serverID != nil && model.server.isConnected) }

    var body: some View {
        Button { model.watchLive(channel) } label: {
            ZStack {
                Color.black
                if let player {
                    PlayerLayerView(player: player)
                } else if previewable {
                    ProgressView().tint(.white)
                } else {
                    ChannelTile(channel: channel, size: 72)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Preview of \(channel.name), watch live")
        .onAppear { visible = true; model.highlightedChannel = channel.key }
        .onChange(of: channel.key) { _, key in model.highlightedChannel = key }
        .onDisappear { visible = false }
        .task(id: wanted) {
            stop()
            guard wanted != nil else { return }
            // Don't start a stream for every row you pass over.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            if let url = channel.streamURL { return play(url) }
            guard let video = try? await model.server.watchLive(channel), let session = video.liveSession else { return }
            let server = model.server
            // Stay a moment after moving on: tapping to watch then joins the stream already running.
            defer {
                Task {
                    try? await Task.sleep(for: .seconds(10))
                    await server.leave(session)
                }
            }
            guard !Task.isCancelled, let url = video.url else { return }
            play(url)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { try? await server.keepAlive(session) }
            }
        }
    }

    private func play(_ url: URL) {
        let next = AVPlayer(url: url)
        next.isMuted = true
        next.allowsExternalPlayback = false
        next.preventsDisplaySleepDuringVideoPlayback = false
        next.play()
        player = next
    }

    private func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

private struct ProgrammeBlock: View {
    var programme: Programme

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(programme.title).font(.zed(13.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary.opacity(0.9))
            Text(programme.time).font(.zed(11.5)).lineLimit(1).foregroundStyle(Palette.textTertiary)
        }
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        .overlay(alignment: .leading) {
            if programme.isLive { Rectangle().fill(Palette.live).frame(width: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
