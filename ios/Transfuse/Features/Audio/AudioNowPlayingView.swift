import SwiftUI

/// Audio Now Playing (design 2a iPhone): large art, scrubber, transport, glass utility bar.
struct AudioNowPlayingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showsLyrics = false
    @State private var showsAirPlay = false
    @State private var showsEQ = false
    @State private var addingToPlaylist = false

    var body: some View {
        @Bindable var model = model
        let track = model.nowPlaying

        VStack(spacing: 0) {
            HStack {
                GlassCircleButton(systemImage: "chevron.down", size: 36, label: "Close") { dismiss() }
                Spacer()
                VStack(spacing: 2) {
                    Eyebrow(text: live ? "Live Radio" : "Playing from Album", color: Palette.textSecondary, size: 10)
                    Text(live ? (model.audio.currentRadio?.genre.isEmpty == false ? model.audio.currentRadio!.genre : "On air") : track.album)
                        .font(.zed(13, .semibold)).foregroundStyle(Palette.textPrimary)
                }
                Spacer()
                NowPlayingMenu(live: live, itemID: model.audio.currentJellyfinItem?.id,
                               onEQ: { showsEQ = true }, onLyrics: { showsLyrics = true }, onAirPlay: { showsAirPlay = true },
                               onPlaylist: { addingToPlaylist = true },
                               onMix: { if let item = model.audio.currentJellyfinItem { model.startInstantMix(from: item) } })
                    .equatable()
            }
            .padding(.top, 12)

            Spacer(minLength: 16)

            RemoteArtwork(url: track.artwork, cornerRadius: 18, hue: 165)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.35), radius: 30, y: 20)
                .frame(maxWidth: 520)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.zed(23, .bold)).tracking(-0.4).lineLimit(1).foregroundStyle(Palette.textPrimary)
                    Text(live ? (model.audio.streamTitle ?? track.artist) : track.artist)
                        .font(.zed(17, .medium)).lineLimit(2).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                if live {
                    LiveBadge(compact: false)
                } else {
                    GlassCircleButton(systemImage: model.isNowPlayingLiked ? "heart.fill" : "heart", size: 36,
                                      label: model.isNowPlayingLiked ? "Unlike" : "Like") { model.toggleNowPlayingLike() }
                        .foregroundStyle(model.isNowPlayingLiked ? Palette.live : Palette.textPrimary)
                }
            }
            .padding(.top, 30)

            if live {
                HStack(spacing: 10) {
                    if model.audio.isPlaying { Waveform(tint: Palette.highlight, bars: 14, height: 28) }
                    Text(model.audio.isLoading ? "Tuning…" : model.audio.isPlaying ? "Listening live" : "Paused")
                        .font(.zCaption).foregroundStyle(Palette.textTertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.top, 18)
            } else {
                VStack(spacing: 8) {
                    Slider(value: $model.audioPosition, in: 0...max(track.duration, 1))
                        .tint(Palette.textPrimary)
                    HStack {
                        Text(model.audioPosition.clock)
                        Spacer()
                        Text("-" + (track.duration - model.audioPosition).clock)
                    }
                    .font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
                }
                .padding(.top, 18)
            }

            HStack {
                if !live {
                    transportButton("shuffle", label: model.audio.isShuffled ? "Shuffle on" : "Shuffle off", size: 18,
                                    dim: true, active: model.audio.isShuffled) { model.audio.toggleShuffle() }
                    Spacer()
                    transportButton("backward.end.fill", label: "Previous", size: 26) { model.audio.previous() }
                    Spacer()
                }
                Button { model.isAudioPlaying.toggle() } label: {
                    Image(systemName: model.isAudioPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Palette.primaryButtonText)
                        .frame(width: 70, height: 70)
                        .background(Palette.primaryButtonFill, in: Circle())
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isAudioPlaying ? "Pause" : "Play")
                if !live {
                    Spacer()
                    transportButton("forward.end.fill", label: "Next", size: 26) { model.audio.next() }
                    Spacer()
                    transportButton(model.audio.repeatMode == .one ? "repeat.1" : "repeat", label: repeatLabel, size: 18,
                                    dim: true, active: model.audio.repeatMode != .off) { model.audio.cycleRepeat() }
                }
            }
            .padding(.top, 22)

            Spacer(minLength: 20)

            GlassEffectContainer {
                HStack {
                    utility("quote.bubble", label: "Lyrics") { showsLyrics = true }
                    utility("airplayaudio", label: "AirPlay") { showsAirPlay = true }
                    if !live {
                        utility("slider.vertical.3", label: "Equalizer") { showsEQ = true }
                    }
                }
                .frame(height: 56)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [Palette.heroTop, Palette.background], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
        .presentationDragIndicator(.hidden)
        .fullScreenCover(isPresented: $showsLyrics) { LyricsView() }
        .sheet(isPresented: $showsAirPlay) { AirPlaySheet() }
        .sheet(isPresented: $addingToPlaylist) {
            if let item = model.audio.currentJellyfinItem { AddToPlaylistSheet(items: [item]) }
        }
        .sheet(isPresented: $showsEQ) { NavigationStack { EqualizerView() }.presentationDetents([.large]) }
    }

    private var live: Bool { model.audio.isLive }

    private var repeatLabel: String {
        switch model.audio.repeatMode {
        case .off: "Repeat off"
        case .all: "Repeat all"
        case .one: "Repeat one"
        }
    }

    private func transportButton(_ systemImage: String, label: String, size: CGFloat, dim: Bool = false, active: Bool = false,
                                 action: @escaping () -> Void = {}) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? Palette.accent : dim ? Palette.textSecondary : Palette.textPrimary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func utility(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Palette.textPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

#Preview {
    AudioNowPlayingView().environment(AppModel())
}

private struct NowPlayingMenu: View, @preconcurrency Equatable {
    var live: Bool
    var itemID: String?
    var onEQ: () -> Void
    var onLyrics: () -> Void
    var onAirPlay: () -> Void
    var onPlaylist: () -> Void
    var onMix: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.live == b.live && a.itemID == b.itemID }

    var body: some View {
        Menu {
            if !live {
                Button(action: onEQ) { Label("Equalizer", systemImage: "slider.vertical.3") }
            }
            Button(action: onLyrics) { Label("Lyrics", systemImage: "quote.bubble") }
            Button(action: onAirPlay) { Label("AirPlay & Output", systemImage: "airplayaudio") }
            if itemID != nil {
                Divider()
                Button(action: onPlaylist) { Label("Add to Playlist…", systemImage: "text.badge.plus") }
                Button(action: onMix) { Label("Instant Mix", systemImage: "dot.radiowaves.left.and.right") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(width: 36, height: 36)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel("More")
    }
}
