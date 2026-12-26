import SwiftUI

/// Routes pushed inside Audio (also reachable from channel hubs).
enum AudioRoute: Hashable {
    case station(RadioStation)
    case artist
    case playlist(Playlist)
    case smartPlaylist
    case coverFlow
    case tuner
    case equalizer
    case jellyfinAlbum(JellyfinItem)
    case jellyfinArtist(JellyfinItem)
    case jellyfinArtistID(String)
    case jellyfinPlaylist(JellyfinItem)
    case jellyfinSongs(JellyfinSongList)
}

struct AudioDestination: View {
    var route: AudioRoute

    var body: some View {
        switch route {
        case .station(let station): RadioStationView(station: station)
        case .artist: ArtistView()
        case .playlist(let playlist): PlaylistDetailView(playlist: playlist)
        case .smartPlaylist: SmartPlaylistView()
        case .coverFlow: CoverFlowView()
        case .tuner: TasteTunerView()
        case .equalizer: EqualizerView()
        case .jellyfinAlbum(let album): JellyfinAlbumView(album: album)
        case .jellyfinArtist(let artist): JellyfinArtistView(artist: artist)
        case .jellyfinArtistID(let id): JellyfinArtistLoader(id: id)
        case .jellyfinPlaylist(let playlist): JellyfinPlaylistView(playlist: playlist)
        case .jellyfinSongs(let list): JellyfinSongsView(list: list)
        }
    }
}

/// Station tile used in the radio grid and channel hubs (design 6a / 7a).
struct StationRow: View {
    var station: RadioStation
    var showsPlay = false

    var body: some View {
        HStack(spacing: 14) {
            StationArt(hue: station.hue, size: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(station.name).font(.zed(15, .bold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text(station.detail).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                HStack(spacing: 8) {
                    LiveBadge(compact: true)
                    Label(station.listeners, systemImage: "headphones").font(.zed(11.5)).foregroundStyle(Palette.textTertiary)
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
            if showsPlay {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Palette.primaryButtonText)
                    .frame(width: 44, height: 44)
                    .background(Palette.primaryButtonFill, in: Circle())
            }
        }
        .padding(15)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

struct StationArt: View {
    var hue: Double
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
            .fill(LinearGradient(colors: [Color.tile(hue: hue, brightness: 0.7), Color.tile(hue: hue, brightness: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: size * 0.38)).foregroundStyle(.white))
            .overlay(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Now-playing bar for radio with animated waveform (design 6a).
struct RadioNowPlayingBar: View {
    var station: RadioStation
    @Binding var isPlaying: Bool
    @State private var favorite = false

    var body: some View {
        HStack(spacing: 16) {
            StationArt(hue: station.hue, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(station.name).font(.zed(15, .bold)).lineLimit(1)
                    LiveBadge(compact: true)
                }
                Text("Now: \(station.nowPlaying)").font(.zed(12.5)).lineLimit(1).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 8)
            if isPlaying { Waveform(tint: Palette.highlight, bars: 8, height: 34).frame(maxWidth: 80) }
            Button { favorite.toggle() } label: { Image(systemName: favorite ? "heart.fill" : "heart") }
                .foregroundStyle(favorite ? Palette.live : Palette.textSecondary)
                .accessibilityLabel(favorite ? "Unfavorite" : "Favorite")
            Button { isPlaying.toggle() } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Palette.primaryButtonText)
                    .frame(width: 52, height: 52)
                    .background(Palette.primaryButtonFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
        }
        .foregroundStyle(Palette.textPrimary)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Radio station detail (design 7a): hero + on-air track, Recently Played / Schedule / About.
struct RadioStationView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case recent = "Recently Played", schedule = "Schedule", about = "About"
        var id: Self { self }
    }

    var station: RadioStation

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tab: Tab = .recent
    @State private var isPlaying = true
    @State private var saved: Set<UUID> = []
    @State private var favorite = false

    var body: some View {
        ScrollView {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 0) {
                    hero.frame(width: 440)
                    Divider()
                    detail.padding(34)
                }
            } else {
                VStack(spacing: 0) {
                    hero
                    detail.padding(20)
                }
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(station.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            StationArt(hue: station.hue, size: 180)
                .shadow(color: .black.opacity(0.4), radius: 25, y: 24)
                .padding(.bottom, 22)
            HStack(spacing: 8) {
                Text(station.name).font(.zed(28, .heavy)).tracking(-0.6).foregroundStyle(Palette.textPrimary)
                LiveBadge(compact: true)
            }
            Text("\(station.detail) · Streaming 128 kbps AAC.").font(.zed(14)).foregroundStyle(Palette.textSecondary).padding(.top, 6)
            Label("\(station.listeners) listening now", systemImage: "headphones").font(.zed(12.5)).foregroundStyle(Palette.textTertiary).padding(.top, 8)

            Eyebrow(text: "On Air Now", color: Palette.highlight, size: 10).padding(.top, 34).padding(.bottom, 8)
            Text("So What").font(.zed(20, .bold)).tracking(-0.4).foregroundStyle(Palette.textPrimary)
            Text("Miles Davis · \(station.nowPlaying)").font(.zed(14)).foregroundStyle(Palette.textSecondary).padding(.top, 2)
            HStack(spacing: 16) {
                Button { isPlaying.toggle() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Palette.primaryButtonText)
                        .frame(width: 60, height: 60)
                        .background(Palette.primaryButtonFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                if isPlaying { Waveform(tint: Palette.highlight, bars: 7, height: 34) }
                Spacer()
                GlassCircleButton(systemImage: favorite ? "heart.fill" : "heart", size: 44, label: "Favorite") { favorite.toggle() }
                    .foregroundStyle(favorite ? Palette.live : Palette.textPrimary)
            }
            .padding(.top, 20)
        }
        .padding(30)
        .background(alignment: .top) {
            LinearGradient(colors: [Color.tile(hue: station.hue, brightness: 0.5).opacity(0.5), .clear], startPoint: .top, endPoint: .center)
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)
            .padding(.bottom, 24)

            switch tab {
            case .recent:
                Text("Recently Played").font(.zed(18, .bold)).foregroundStyle(Palette.textPrimary).padding(.bottom, 14)
                ForEach(MockData.recentlyPlayed) { track in
                    HStack(spacing: 14) {
                        ArtPlaceholder(cornerRadius: 10).frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.zed(15, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                            Text(track.artist).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        Text(track.time).font(.zed(12.5)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                        Button {
                            if saved.contains(track.id) { saved.remove(track.id) } else { saved.insert(track.id) }
                        } label: {
                            Image(systemName: saved.contains(track.id) ? "checkmark" : "plus")
                                .frame(width: 34, height: 34)
                                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(saved.contains(track.id) ? Palette.success : Palette.textSecondary)
                        .accessibilityLabel(saved.contains(track.id) ? "Added to library" : "Add to library")
                    }
                    .padding(.vertical, 11)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                }
                upNext.padding(.top, 22)
            case .schedule:
                upNext
            case .about:
                Text("Listener-powered radio from \(station.detail.components(separatedBy: " · ").first ?? "the city"), streaming eclectic sets, live sessions and long-form shows around the clock.")
                    .font(.zed(15)).lineSpacing(4).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Up Next on Air").font(.zed(14, .bold)).foregroundStyle(Palette.textPrimary.opacity(0.8))
            ViewThatFits {
                HStack(spacing: 10) { slots }
                VStack(spacing: 10) { slots }
            }
        }
    }

    @ViewBuilder private var slots: some View {
        ForEach(MockData.radioSchedule) { slot in
            VStack(alignment: .leading, spacing: 3) {
                if slot.onAir { Eyebrow(text: "On Air", color: Palette.highlight, size: 9.5).padding(.bottom, 2) }
                Text(slot.title).font(.zed(14, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text(slot.when).font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 13)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }
}
