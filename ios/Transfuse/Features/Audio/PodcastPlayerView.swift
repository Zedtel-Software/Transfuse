import SwiftUI

/// Podcast Now Playing: the real episode when one is playing, else the design's demo.
struct PodcastPlayerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let episode = model.audio.currentPodcast {
            LivePodcastPlayerView(episode: episode)
        } else {
            DemoPodcastPlayerView()
        }
    }
}

/// Podcast Now Playing (design 4a) with Chapters and a searchable transcript (design 8a), on the
/// design's sample episode.
struct DemoPodcastPlayerView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case chapters = "Chapters", transcript = "Transcript"
        var id: Self { self }
    }

    var episode: PodcastEpisode = MockData.podcasts[0]

    @Environment(\.dismiss) private var dismiss
    @State private var position: TimeInterval = 547
    @State private var isPlaying = true
    @State private var speed: Double = 2
    @State private var pane: Pane = .chapters
    @State private var showsSleep = false
    @State private var query = ""
    @State private var searching = false

    private let duration: TimeInterval = 2280

    private var activeChapter: Int {
        MockData.podcastChapters.lastIndex { $0.fraction <= position / duration } ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassCircleButton(systemImage: "chevron.down", size: 36, label: "Close") { dismiss() }
                Spacer()
                Eyebrow(text: "Podcast · Ep 112", color: Palette.accent, size: 10)
                Spacer()
                GlassCircleButton(systemImage: pane == .transcript ? "magnifyingglass" : "ellipsis", size: 36, label: pane == .transcript ? "Search transcript" : "More") {
                    if pane == .transcript { searching.toggle() }
                }
            }
            .padding(.top, 12)

            HStack(spacing: 15) {
                ArtPlaceholder(cornerRadius: 16, hue: 190)
                    .frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.4), radius: 17, y: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text("The Frozen Sound").font(.zed(20, .bold)).tracking(-0.4).foregroundStyle(Palette.textPrimary)
                    Text(episode.show).font(.zed(14)).foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 24)

            VStack(spacing: 8) {
                Slider(value: $position, in: 0...duration).tint(Palette.accent)
                HStack {
                    Text(position.clock)
                    Spacer()
                    Text("-" + (duration - position).clock)
                }
                .font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
            }
            .padding(.top, 22)

            HStack {
                skip(-15)
                Spacer()
                Button { isPlaying.toggle() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Palette.primaryButtonText)
                        .frame(width: 70, height: 70)
                        .background(Palette.primaryButtonFill, in: Circle())
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                Spacer()
                skip(30)
            }
            .padding(.horizontal, 30)
            .padding(.top, 14)

            HStack(spacing: 10) {
                Menu {
                    ForEach([0.75, 1, 1.25, 1.5, 2, 2.5], id: \.self) { value in
                        Button(String(format: "%g× Speed", value)) { speed = value }
                    }
                } label: {
                    Text(String(format: "%g× Speed", speed))
                        .font(.zed(14, .bold))
                        .foregroundStyle(Palette.accent)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(Palette.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.accent.opacity(0.35), lineWidth: 1))
                }
                Button { showsSleep = true } label: {
                    Label("Sleep", systemImage: "moon.zzz")
                        .font(.zed(13.5, .semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .frame(maxWidth: .infinity).frame(height: 42)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(.top, 20)

            Picker("Pane", selection: $pane) {
                ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.top, 22)

            if searching && pane == .transcript {
                TextField("Search transcript", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(.top, 10)
            }

            ScrollView {
                switch pane {
                case .chapters: chapters
                case .transcript: transcript
                }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [Color.tile(hue: 190, brightness: 0.3).opacity(0.6), Palette.background], startPoint: .top, endPoint: .center).ignoresSafeArea()
        }
        .task(id: isPlaying) {
            while isPlaying && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                position = min(position + speed, duration)
            }
        }
        .sheet(isPresented: $showsSleep) { SleepModeSheet(episodeRemaining: duration - position) }
    }

    private func skip(_ seconds: Double) -> some View {
        Button { position = min(max(position + seconds, 0), duration) } label: {
            VStack(spacing: 3) {
                Image(systemName: seconds < 0 ? "gobackward.15" : "goforward.30").font(.system(size: 28))
            }
            .foregroundStyle(Palette.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(seconds < 0 ? "Back 15 seconds" : "Forward 30 seconds")
    }

    private var chapters: some View {
        VStack(spacing: 0) {
            ForEach(Array(MockData.podcastChapters.enumerated()), id: \.offset) { index, chapter in
                Button { position = chapter.fraction * duration } label: {
                    HStack(spacing: 12) {
                        Circle().fill(Palette.accent).frame(width: 7, height: 7)
                            .shadow(color: Palette.accent, radius: 4)
                            .opacity(index == activeChapter ? 1 : 0)
                        Text(chapter.title).font(.zed(14, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary.opacity(0.9))
                        Spacer()
                        Text(chapter.time).font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
                    }
                    .padding(.vertical, 9)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == activeChapter ? .isSelected : [])
            }
        }
    }

    private var transcript: some View {
        let lines = MockData.transcript.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                let active = query.isEmpty && index == 1
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(line.speaker).font(.mono(10, .bold)).tracking(1)
                            .foregroundStyle(line.speaker == "HOST" ? Palette.accent : Palette.highlight)
                        Text(line.time).font(.zed(11)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                    }
                    Text(line.text)
                        .font(.zed(17, active ? .semibold : .regular))
                        .lineSpacing(5)
                        .foregroundStyle(active ? Palette.textPrimary : Palette.textPrimary.opacity(0.7))
                }
                .opacity(active || !query.isEmpty ? 1 : 0.55)
            }
            if lines.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .padding(.vertical, 8)
    }
}

/// Synced lyrics (design 8a): the current line is bright and scaled; past lines dim. Jellyfin
/// songs show their own lyrics (LRC timing follows playback, tap a line to jump there); the
/// design's demo plays otherwise.
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var demoLine = 2
    @State private var lyrics: JellyfinLyrics?
    @State private var loading = false

    private var jellyfinID: String? { model.audio.current?.track.jellyfinID }
    private var lines: [String] {
        if jellyfinID != nil { return lyrics?.lyrics.map(\.text) ?? [] }
        return MockData.lyrics.map(\.text)
    }
    /// The highlighted line: from the clock for synced lyrics, none for plain ones.
    private var current: Int? {
        guard jellyfinID != nil else { return demoLine }
        guard let lyrics, lyrics.isSynced else { return nil }
        let now = model.audioPosition + 0.25
        return lyrics.lyrics.lastIndex { ($0.time ?? 0) <= now } ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassCircleButton(systemImage: "chevron.down", size: 36, label: "Close") { dismiss() }
                Spacer()
                HStack(spacing: 12) {
                    RemoteArtwork(url: model.nowPlaying.artwork, cornerRadius: 10, hue: 165).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.nowPlaying.title).font(.zed(15, .bold)).lineLimit(1)
                        Text(model.nowPlaying.artist).font(.zed(12.5)).lineLimit(1).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer()
                Color.clear.frame(width: 36, height: 36)
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)

            if lines.isEmpty {
                Spacer()
                if loading {
                    ProgressView().tint(.white)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "quote.bubble").font(.system(size: 34)).foregroundStyle(.white.opacity(0.5))
                        Text("No lyrics for this song").font(.zed(19, .bold))
                        Text("Jellyfin shows lyrics from .lrc or .txt files beside the song, or from a lyrics plugin.")
                            .font(.zed(13.5)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(.horizontal, 40)
                }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 26) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Text(line.isEmpty ? "♪" : line)
                                    .font(.zed(25, .heavy))
                                    .tracking(-0.4)
                                    .foregroundStyle(.white.opacity(opacity(index)))
                                    .scaleEffect(index == current ? 1.04 : 1, anchor: .leading)
                                    .id(index)
                                    .onTapGesture { jump(to: index) }
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 44)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(.snappy, value: current)
                    }
                    .onChange(of: current) { _, value in
                        if let value { withAnimation { proxy.scrollTo(value, anchor: .center) } }
                    }
                }
            }

            VStack(spacing: 20) {
                ProgressTrack(value: model.audioPosition / max(model.nowPlaying.duration, 1), height: 5, tint: .white)
                HStack {
                    Label(lyrics.map { $0.isSynced ? "Synced" : "Lyrics" } ?? "Lyrics", systemImage: "quote.bubble.fill")
                        .font(.zed(13, .bold))
                        .padding(.horizontal, 14).frame(height: 38)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
                    Spacer()
                    HStack(spacing: 22) {
                        Button { model.audio.previous() } label: { Image(systemName: "backward.end.fill") }
                            .accessibilityLabel("Previous")
                        Button { model.isAudioPlaying.toggle() } label: {
                            Image(systemName: model.isAudioPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color(hex: 0x071814))
                                .frame(width: 56, height: 56)
                                .background(.white, in: Circle())
                        }
                        .accessibilityLabel(model.isAudioPlaying ? "Pause" : "Play")
                        Button { model.audio.next() } label: { Image(systemName: "forward.end.fill") }
                            .accessibilityLabel("Next")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 22))
                    Spacer()
                    Image(systemName: "airplayaudio")
                        .frame(width: 38, height: 38)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 30)
        }
        .foregroundStyle(.white)
        .background {
            LinearGradient(colors: [Color.tile(hue: ThemeSettings.shared.accent.hue, brightness: 0.4), Color(hex: 0x071814)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.7))
                .ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .task(id: jellyfinID) {
            guard let jellyfinID else { return }
            lyrics = nil
            loading = true
            lyrics = (try? await model.jellyfin.lyrics(forTrackID: jellyfinID)) ?? nil
            loading = false
        }
        .task {
            // The design's demo advances on its own.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                if jellyfinID == nil, model.isAudioPlaying { withAnimation(.snappy) { demoLine = (demoLine + 1) % MockData.lyrics.count } }
            }
        }
    }

    private func opacity(_ index: Int) -> Double {
        guard let current else { return 0.85 } // plain lyrics: all readable
        return index == current ? 1 : (index < current ? 0.28 : 0.5)
    }

    private func jump(to index: Int) {
        if jellyfinID == nil {
            withAnimation(.snappy) { demoLine = index }
        } else if let time = lyrics?.lyrics[index].time {
            model.audio.seek(to: time)
        }
    }
}

/// Artist page with discography and tour dates (design 8a).
struct ArtistView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var following = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [Color.tile(hue: 300, brightness: 0.45), Palette.background], startPoint: .topLeading, endPoint: .bottom)
                        .overlay { Stripes(spacing: 18) }
                        .frame(height: 320)
                    LinearGradient(colors: [Palette.background, .clear], startPoint: .bottom, endPoint: .center).frame(height: 320)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .bottom, spacing: 24) { portrait; nameBlock; Spacer(); actions }
                        VStack(alignment: .leading, spacing: 16) { HStack(alignment: .bottom, spacing: 18) { portrait; nameBlock }; actions }
                    }
                    .padding(.horizontal, 20)
                }

                Text("Marah Vane writes coastal folk about tides, distance, and the things we leave on shore. Her fourth record, \(Text("Slow Tides").foregroundStyle(Palette.textPrimary)), arrived in 2025 to wide acclaim.")
                    .font(.zed(14.5)).lineSpacing(4).foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 22)

                Rail(title: "Discography", items: MockData.discography, spacing: 16) { album in
                    Button { model.showsAudioPlayer = true } label: { AlbumCard(album: album, size: 112) }.buttonStyle(.plain)
                }
                .padding(.top, 26)

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SectionHeader(title: "On Tour")
                        Button("See all dates") {}.font(.zed(13, .semibold)).foregroundStyle(Palette.accent)
                    }
                    GroupCard {
                        ForEach(Array(MockData.tourDates.enumerated()), id: \.offset) { index, date in
                            TourRow(date: date)
                                .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) } }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 26)
                .padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private var portrait: some View {
        Circle()
            .fill(LinearGradient(colors: [Color.tile(hue: 300, brightness: 0.7), Color.tile(hue: 290, brightness: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: sizeClass == .regular ? 150 : 110, height: sizeClass == .regular ? 150 : 110)
            .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 2))
            .shadow(color: .black.opacity(0.4), radius: 20, y: 20)
            .accessibilityHidden(true)
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Artist", color: Palette.textSecondary)
            Text("Marah Vane").font(.zed(sizeClass == .regular ? 46 : 34, .heavy)).tracking(-1.2).foregroundStyle(Palette.textPrimary)
            Text("1.2M monthly listeners · Indie / Folk · Vancouver").font(.zed(13.5)).foregroundStyle(Palette.textSecondary)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            PrimaryButton(title: "Play") { model.showsAudioPlayer = true }
            GlassButton(title: following ? "Following" : "Follow") { following.toggle() }
        }
    }
}

private struct TourRow: View {
    var date: TourDate

    var body: some View {
        HStack(spacing: 18) {
            VStack(spacing: 0) {
                Text(date.day).font(.mono(15, .heavy))
                Text(date.month).font(.mono(10)).tracking(1).foregroundStyle(Palette.textSecondary)
            }
            .frame(width: 58)
            .foregroundStyle(Palette.textPrimary)
            Rectangle().fill(Palette.stroke).frame(width: 1, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(date.city).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                Text(date.venue).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            }
            Spacer()
            Button(date.status.rawValue) {}
                .font(.zed(13, .semibold))
                .padding(.horizontal, 18).frame(height: 36)
                .foregroundStyle(foreground)
                .background(background, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(border, lineWidth: 1))
                .disabled(date.status == .soldOut)
        }
        .padding(.horizontal, 18).padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    private var foreground: Color {
        switch date.status {
        case .tickets: Palette.primaryButtonText
        case .low: Palette.highlight
        case .soldOut: Palette.textTertiary
        }
    }

    private var background: Color {
        switch date.status {
        case .tickets: Palette.primaryButtonFill
        case .low: Palette.highlight.opacity(0.16)
        case .soldOut: Palette.surface
        }
    }

    private var border: Color {
        switch date.status {
        case .tickets: .clear
        case .low: Palette.highlight.opacity(0.4)
        case .soldOut: Palette.stroke
        }
    }
}

/// Cover Flow (design 8a): 3D album carousel with floor reflections.
struct CoverFlowView: View {
    @Environment(AppModel.self) private var model
    @State private var index = 2
    @GestureState private var drag: CGFloat = 0

    private let albums = MockData.coverFlow

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width * 0.55, 300)
            VStack(spacing: 0) {
                Eyebrow(text: "Cover Flow", color: .white.opacity(0.4), size: 12).padding(.top, 20)
                Spacer()
                ZStack {
                    ForEach(Array(albums.enumerated()), id: \.offset) { i, album in
                        let offset = Double(i - index) + Double(drag / size)
                        cover(album, size: size)
                            .rotation3DEffect(.degrees(max(-55, min(55, -offset * 52))), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                            .scaleEffect(abs(offset) < 0.5 ? 1.12 : 0.86)
                            .offset(x: xOffset(offset, size: size))
                            .zIndex(10 - abs(offset))
                            .onTapGesture {
                                if i == index { model.showsAudioPlayer = true } else { withAnimation(.snappy) { index = i } }
                            }
                    }
                }
                .frame(height: size * 1.4)
                .gesture(
                    DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation.width }
                        .onEnded { value in
                            let steps = Int((-value.translation.width / (size * 0.5)).rounded())
                            withAnimation(.snappy) { index = min(max(index + steps, 0), albums.count - 1) }
                        }
                )
                Spacer()
                VStack(spacing: 4) {
                    Text(albums[index].title).font(.zed(26, .heavy)).tracking(-0.5)
                    Text("\(albums[index].artist) · 2025 · 11 tracks").font(.zed(15)).foregroundStyle(.white.opacity(0.5))
                    HStack(spacing: 6) {
                        ForEach(albums.indices, id: \.self) { i in
                            Capsule().fill(.white.opacity(i == index ? 1 : 0.25)).frame(width: i == index ? 20 : 7, height: 7)
                        }
                    }
                    .padding(.top, 12)
                }
                .padding(.bottom, 40)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .background(RadialGradient(colors: [Color(hex: 0x12403A), Color(hex: 0x050E0C)], center: .init(x: 0.5, y: 0.3), startRadius: 50, endRadius: 700).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .navigationTitle("Cover Flow")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(index + 1, albums.count - 1)
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
    }

    /// Centre cover at 0; neighbours fan out with tighter spacing the further they are.
    private func xOffset(_ offset: Double, size: CGFloat) -> CGFloat {
        let distance = CGFloat(abs(offset))
        let direction: CGFloat = offset < 0 ? -1 : 1
        if distance < 1 { return CGFloat(offset) * size * 0.45 }
        return direction * (size * 0.45 + (distance - 1) * size * 0.25)
    }

    private func cover(_ album: Album, size: CGFloat) -> some View {
        VStack(spacing: 0) {
            ArtPlaceholder(cornerRadius: 16, hue: album.hue)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.5), radius: 30, y: 30)
            ArtPlaceholder(cornerRadius: 16, hue: album.hue)
                .frame(width: size, height: size * 0.25, alignment: .top)
                .clipped()
                .scaleEffect(x: 1, y: -1)
                .opacity(0.3)
                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
        }
        .accessibilityLabel("\(album.title), \(album.artist)")
    }
}
