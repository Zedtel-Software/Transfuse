import SwiftUI

/// Playlists (design 9a): sidebar of playlists on iPad, list on iPhone.
struct PlaylistsView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var playlists = MockData.playlists
    @State private var selected: Playlist? = MockData.playlists.first

    var body: some View {
        if sizeClass == .regular {
            HStack(spacing: 0) {
                sidebar.frame(width: 280)
                Divider()
                if let selected { PlaylistDetailView(playlist: selected) } else { Spacer() }
            }
            .navigationTitle("Playlists")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            List {
                NavigationLink(value: AudioRoute.smartPlaylist) { smartRow }
                ForEach(playlists) { playlist in
                    NavigationLink(value: AudioRoute.playlist(playlist)) { row(playlist) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Playlists")
            .toolbar { addButton }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Playlists").font(.zed(19, .heavy)).tracking(-0.4)
                    Spacer()
                    Button { add() } label: { Image(systemName: "plus").frame(width: 32, height: 32) }
                        .buttonStyle(.glass)
                        .accessibilityLabel("New playlist")
                }
                .padding(.horizontal, 8).padding(.bottom, 14)
                NavigationLink(value: AudioRoute.smartPlaylist) { smartRow.padding(10) }
                    .buttonStyle(.plain)
                ForEach(playlists) { playlist in
                    Button { selected = playlist } label: {
                        row(playlist)
                            .padding(10)
                            .background(selected?.id == playlist.id ? Palette.surfaceStrong : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background(Palette.backgroundRaised)
    }

    private var smartRow: some View {
        HStack(spacing: 13) {
            IconTile(systemImage: "sparkles", tint: Palette.success, size: 44, filled: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your Likes, Extended").font(.zed(14.5, .semibold)).foregroundStyle(Palette.textPrimary)
                Text("Smart playlist · auto-updating").font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func row(_ playlist: Playlist) -> some View {
        HStack(spacing: 13) {
            ArtPlaceholder(cornerRadius: 10, hue: playlist.hue).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title).font(.zed(14.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text("\(playlist.count) tracks").font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var addButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { add() } label: { Image(systemName: "plus") }.accessibilityLabel("New playlist")
        }
    }

    private func add() {
        let playlist = Playlist(title: "New Playlist \(playlists.count - 4)", count: 0, hue: Double.random(in: 0...360))
        playlists.append(playlist)
        selected = playlist
    }
}

/// Playlist detail with per-track like hearts (design 9a).
struct PlaylistDetailView: View {
    var playlist: Playlist

    @Environment(AppModel.self) private var model

    private var likeCount: Int { MockData.playlistTracks.filter { model.likedTracks.contains($0.title) }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionHeader(eyebrow: "Playlist", title: playlist.title, hue: playlist.hue,
                                 subtitle: Text("\(playlist.count) tracks · 3h 12m · \(Text("\(likeCount) liked").foregroundStyle(Palette.live))")) {
                    ArtPlaceholder(cornerRadius: 16, hue: playlist.hue)
                } action: {
                    model.showsAudioPlayer = true
                }

                HStack(spacing: 16) {
                    Text("#").frame(width: 20, alignment: .leading)
                    Text("TITLE").frame(maxWidth: .infinity, alignment: .leading)
                    Text("LIKE").frame(width: 60)
                    Text("TIME").frame(width: 44, alignment: .trailing)
                }
                .font(.mono(10.5)).tracking(1).foregroundStyle(Palette.textTertiary)
                .padding(.horizontal, 12).padding(.bottom, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                .padding(.top, 22)

                ForEach(MockData.playlistTracks) { track in
                    TrackRow(track: track, liked: model.likedTracks.contains(track.title)) {
                        withAnimation(.snappy) { model.toggleLike(track.title) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TrackRow: View {
    var track: PlaylistTrack
    var liked: Bool
    var onLike: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text("\(track.number)").font(.zed(14)).monospacedDigit().foregroundStyle(Palette.textTertiary).frame(width: 20, alignment: .leading)
            ArtPlaceholder(cornerRadius: 8).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.zed(15, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text(track.artist).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onLike) {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(liked ? .white : Palette.textSecondary)
                    .frame(width: 38, height: 38)
                    .background(liked ? Palette.live : Palette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(liked ? Palette.live : Palette.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .frame(width: 60)
            .accessibilityLabel(liked ? "Unlike \(track.title)" : "Like \(track.title)")
            Text(track.duration).font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary).frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
    }
}

/// Header for playlists / smart playlists: art, eyebrow, big title, play button.
struct CollectionHeader<Art: View>: View {
    var eyebrow: String
    var title: String
    var hue: Double
    var subtitle: Text
    @ViewBuilder var art: Art
    var action: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 22) {
                artView
                info
                Spacer()
                playButton
            }
            VStack(alignment: .leading, spacing: 16) {
                artView
                HStack(alignment: .bottom) { info; Spacer(); playButton }
            }
        }
        .padding(.top, 24)
        .background(alignment: .top) {
            LinearGradient(colors: [Color.tile(hue: hue, brightness: 0.45).opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 260)
                .padding(.horizontal, -20)
                .padding(.top, -120)
        }
    }

    private var artView: some View {
        art
            .frame(width: sizeClass == .regular ? 160 : 140, height: sizeClass == .regular ? 160 : 140)
            .shadow(color: .black.opacity(0.4), radius: 22, y: 22)
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: eyebrow, color: Palette.textSecondary)
            Text(title).font(.zed(sizeClass == .regular ? 40 : 30, .heavy)).tracking(-1).foregroundStyle(Palette.textPrimary)
            subtitle.font(.zed(13)).foregroundStyle(Palette.textSecondary)
        }
    }

    private var playButton: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Palette.primaryButtonText)
                .frame(width: 52, height: 52)
                .background(Palette.primaryButtonFill, in: Circle())
                .shadow(color: .black.opacity(0.3), radius: 11, y: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(title)")
    }
}

/// Smart Playlist built from likes (design 10a).
struct SmartPlaylistView: View {
    @Environment(AppModel.self) private var model
    @State private var rules: [String] = ["♥ Liked songs", "Similar artists", "Coastal folk"]
    @State private var editing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionHeader(eyebrow: "Smart Playlist · auto-updating", title: "Your Likes, Extended", hue: 150,
                                 subtitle: Text("Built from the tracks you ♥ · refreshes as your taste changes")) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [Color.tile(hue: 150, brightness: 0.7), Color.tile(hue: 150, brightness: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Image(systemName: "star").font(.system(size: 56, weight: .light)).foregroundStyle(.white))
                } action: {
                    model.showsAudioPlayer = true
                }

                FlowLayout(spacing: 9) {
                    Text("RULES").font(.mono(12)).tracking(1).foregroundStyle(Palette.textTertiary).frame(height: 32)
                    ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                        HStack(spacing: 6) {
                            Text(rule)
                            if editing {
                                Button { rules.remove(at: index) } label: { Image(systemName: "xmark.circle.fill") }
                                    .accessibilityLabel("Remove rule \(rule)")
                            }
                        }
                        .font(.zed(12.5, index == 0 ? .semibold : .medium))
                        .foregroundStyle(index == 0 ? Palette.success : Palette.textSecondary)
                        .padding(.horizontal, 13).frame(height: 32)
                        .background(index == 0 ? Palette.success.opacity(0.16) : Palette.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(index == 0 ? Palette.success.opacity(0.4) : Palette.stroke, lineWidth: 1))
                    }
                    if editing {
                        Menu {
                            ForEach(["Recently added", "Played 5+ times", "Jazz", "From the tuner"], id: \.self) { r in
                                Button(r) { rules.append(r) }
                            }
                        } label: {
                            Label("Add rule", systemImage: "plus").font(.zed(12.5, .semibold)).frame(height: 32)
                        }
                    }
                    Button(editing ? "Done" : "Edit rules") { withAnimation { editing.toggle() } }
                        .buttonStyle(.glass)
                        .font(.zed(12.5, .semibold))
                }
                .padding(.top, 22)

                VStack(spacing: 0) {
                    ForEach(MockData.smartTracks) { track in
                        HStack(spacing: 16) {
                            ArtPlaceholder(cornerRadius: 9).frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title).font(.zed(15, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                                Text(track.artist).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 7) {
                                Circle().fill(Palette.success).frame(width: 5, height: 5)
                                Text(track.reason).lineLimit(1)
                            }
                            .font(.zed(11.5)).foregroundStyle(Palette.textSecondary)
                            .padding(.horizontal, 11).frame(height: 28)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                    }
                }
                .padding(.top, 20)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Tune Your Taste (design 9a): like / pass cards that feed recommendations.
struct TasteTunerView: View {
    @State private var index = 0
    @State private var liked = 0
    @State private var passed = 0
    @State private var preview: Double = 0.34

    private var card: Album { MockData.tasteCards[index] }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Eyebrow(text: "Tune Your Taste", color: .white.opacity(0.55))
                Text("Rate to improve picks").font(.zed(26, .heavy)).tracking(-0.5)
                Text("\(index + 1) of \(MockData.tasteCards.count) · we learn from every tap").font(.zed(13)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.top, 20)

            Spacer()
            VStack(spacing: 0) {
                ArtPlaceholder(cornerRadius: 24, hue: card.hue)
                    .frame(width: 230, height: 230)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 30)
                    .id(index)
                    .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                Text(card.title).font(.zed(24, .heavy)).tracking(-0.5).padding(.top, 22)
                Text(card.artist).font(.zed(15)).foregroundStyle(.white.opacity(0.55)).padding(.top, 3)
                HStack(spacing: 10) {
                    Image(systemName: "pause.fill").foregroundStyle(.white.opacity(0.7))
                    ProgressTrack(value: preview, tint: .white)
                    Text("0:10").font(.zed(11)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(width: 200)
                .padding(.top, 18)
            }
            Spacer()

            HStack(spacing: 22) {
                voteButton(systemImage: "hand.thumbsdown", size: 72, label: "Pass") { vote(up: false) }
                tally(liked, "liked", tint: Palette.Zedtel.tealBright)
                Button { vote(up: true) } label: {
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.white)
                        .frame(width: 88, height: 88)
                        .background(LinearGradient(colors: [Palette.Zedtel.tealBright, Palette.Zedtel.teal], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                        .shadow(color: Palette.Zedtel.teal.opacity(0.5), radius: 15, y: 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Like")
                tally(passed, "passed", tint: .white.opacity(0.7))
                voteButton(systemImage: "arrow.uturn.forward", size: 72, label: "Skip") { advance() }
            }
            .padding(.bottom, 24)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [Color.tile(hue: card.hue, brightness: 0.35), Color(hex: 0x071814)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.62))
                .ignoresSafeArea()
                .animation(.easeInOut, value: index)
        }
        .environment(\.colorScheme, .dark)
        .navigationTitle("Tune Your Taste")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func vote(up: Bool) {
        if up { liked += 1 } else { passed += 1 }
        advance()
    }

    private func advance() {
        withAnimation(.snappy) { index = (index + 1) % MockData.tasteCards.count }
    }

    private func tally(_ value: Int, _ label: String, tint: Color) -> some View {
        VStack(spacing: 0) {
            Text("\(value)").font(.zed(13, .bold)).foregroundStyle(tint)
            Text(label).font(.zed(10)).foregroundStyle(.white.opacity(0.4))
        }
        .accessibilityElement(children: .combine)
    }

    private func voteButton(systemImage: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

/// Equalizer with the preset library (design 10a + 11a): music styles + voice presets,
/// live mini preview, and 10 draggable bands.
struct EqualizerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Toggle(isOn: $model.eqEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Equalizer").font(.zed(17, .bold))
                        Text("Preset: \(model.eqPresetName)").font(.zCaption).foregroundStyle(Palette.textSecondary)
                    }
                }
                .tint(Palette.highlight)

                EQBands(bands: model.eqBands, enabled: model.eqEnabled) { index, value in
                    model.setBand(index, to: value)
                }
                .frame(height: 300)
                .opacity(model.eqEnabled ? 1 : 0.4)
                .disabled(!model.eqEnabled)

                presetGroup("Music Styles", MockData.eqStylePresets)
                presetGroup("Voice & Spoken", MockData.eqVoicePresets)

                Text("Drag a band to boost or cut. Voice presets lift 1–4 kHz for clearer dialogue.")
                    .font(.zCaption).foregroundStyle(Palette.textTertiary)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func presetGroup(_ title: String, _ presets: [EQPreset]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Eyebrow(text: title)
            FlowLayout(spacing: 8) {
                ForEach(presets) { preset in
                    ChoiceChip(title: preset.name, selected: model.eqPresetName == preset.name, tint: Palette.highlight) {
                        withAnimation(.snappy) { model.applyEQ(preset) }
                    }
                }
                if title == "Voice & Spoken" {
                    ChoiceChip(title: "Custom", selected: model.eqPresetName == "Custom") {}
                        .allowsHitTesting(false)
                }
            }
        }
        .disabled(!model.eqEnabled)
    }
}

/// Ten vertical EQ sliders (−12…+12 dB).
struct EQBands: View {
    var bands: [Double]
    var enabled: Bool
    var onChange: (Int, Double) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(bands.indices, id: \.self) { index in
                VStack(spacing: 8) {
                    Text((bands[index] > 0 ? "+" : "") + String(Int(bands[index])))
                        .font(.zed(11)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                    GeometryReader { geo in
                        let fill = (bands[index] + 12) / 24 * 0.84 + 0.08
                        ZStack(alignment: .bottom) {
                            Capsule().fill(Palette.textPrimary.opacity(0.1)).frame(width: 6)
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.Zedtel.gold, Palette.Zedtel.goldLight], startPoint: .bottom, endPoint: .top))
                                .frame(width: 6, height: geo.size.height * fill)
                            Circle().fill(.white)
                                .frame(width: 18, height: 18)
                                .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                                .offset(y: -geo.size.height * fill + 9)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            let fraction = 1 - min(max(drag.location.y / geo.size.height, 0), 1)
                            onChange(index, (((fraction - 0.08) / 0.84) * 24 - 12).rounded())
                        })
                    }
                    Text(MockData.eqFrequencies[index]).font(.zed(10)).foregroundStyle(Palette.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("\(MockData.eqFrequencies[index]) hertz")
                .accessibilityValue("\(Int(bands[index])) decibels")
                .accessibilityAdjustableAction { direction in
                    onChange(index, bands[index] + (direction == .increment ? 1 : -1))
                }
            }
        }
    }
}
