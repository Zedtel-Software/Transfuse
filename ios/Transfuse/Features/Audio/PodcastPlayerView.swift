import SwiftUI

/// Podcast Now Playing: the real episode when one is playing, else the design's demo.
struct PodcastPlayerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let episode = model.audio.currentPodcast {
            LivePodcastPlayerView(episode: episode)
        } else {
            ContentUnavailableView("Nothing playing", systemImage: "mic")
        }
    }
}

/// Synced lyrics (design 8a): the current line is bright and scaled; past lines dim. Jellyfin
/// songs show their own lyrics (LRC timing follows playback, tap a line to jump there); the
/// design's demo plays otherwise.
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var lyrics: JellyfinLyrics?
    @State private var loading = false
    @State private var found: [String] = []

    private var song: String? { model.audio.isLive ? model.audio.streamTitle : nil }
    private var jellyfinID: String? { model.audio.current?.track.jellyfinID }
    private var lines: [String] {
        return model.audio.isLive ? found : lyrics?.lyrics.map(\.text) ?? []
    }
    /// The highlighted line: from the clock for synced lyrics, none for plain ones.
    private var current: Int? {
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
                        Text(model.audio.isLive ? (song.map { "LRCLIB has none for “\($0)”." } ?? "This station isn't saying what's playing.")
                             : "Neither Jellyfin nor LRCLIB has lyrics for this one.")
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
                if !model.audio.isLive {
                    ProgressTrack(value: model.audioPosition / max(model.nowPlaying.duration, 1), height: 5, tint: .white)
                }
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
                    RoutePicker(video: false, tint: .white)
                        .accessibilityLabel("AirPlay")
                        .frame(width: 38, height: 38)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 30)
        }
        .task(id: song) {
            found = []
            guard let song else { return }
            loading = true
            let lines = await RadioLyrics.lines(for: song)
            if !Task.isCancelled { found = lines; loading = false }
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
            var result = (try? await model.jellyfin.lyrics(forTrackID: jellyfinID)) ?? nil
            if result == nil {
                result = await RadioLyrics.synced(artist: model.nowPlaying.artist, title: model.nowPlaying.title,
                                                  duration: model.nowPlaying.duration)
            }
            guard !Task.isCancelled else { return }
            lyrics = result
            loading = false
        }
    }

    private func opacity(_ index: Int) -> Double {
        guard let current else { return 0.85 } // plain lyrics: all readable
        return index == current ? 1 : (index < current ? 0.28 : 0.5)
    }

    private func jump(to index: Int) {
        if let time = lyrics?.lyrics[index].time { model.audio.seek(to: time) }
    }
}
