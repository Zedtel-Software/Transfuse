import SwiftUI
import AVKit
import MediaPlayer

/// Audio & Subtitles (design 10a Subtitles manager): embedded tracks, OpenSubtitles matches,
/// and subtitle files from the device.
struct SubtitlesSheet: View {
    var title: String
    /// A real stream: its own audio and subtitle tracks.
    var engine: PlaybackEngine? = nil
    /// A Jellyfin stream: Jellyfin's own track list, switched through the player.
    var jellyfin: JellyfinStream? = nil
    var switching = false
    var onAudio: (JellyfinMediaStream) -> Void = { _ in }
    var onSubtitle: (JellyfinMediaStream?) -> Void = { _ in }
    /// Real streams: OpenSubtitles results and files the player draws itself.
    var identity: MediaIdentity? = nil
    var external: Binding<ExternalSubtitles?>? = nil
    /// The subtitles saved with a download.
    var saved: [SavedSubtitle] = []

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let jellyfin {
                    jellyfinTracks(jellyfin)
                } else if let engine {
                    streamTracks(engine)
                } else {
                    Text("Nothing is playing.").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(20)
                }
                if let external, !saved.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Downloaded Subtitles")
                        ForEach(saved, id: \.self) { track in
                            Button {
                                external.wrappedValue = external.wrappedValue?.label == track.label ? nil : ExternalSubtitles(track)
                            } label: {
                                Label(track.label, systemImage: external.wrappedValue?.label == track.label ? "checkmark.circle.fill" : "circle")
                                    .font(.zed(14)).foregroundStyle(Palette.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 16)
                }
                if let external, jellyfin != nil || engine != nil {
                    ExternalSubtitlesSection(title: title, identity: identity, external: external)
                        .padding(.horizontal, 20).padding(.bottom, 20)
                }
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Audio & Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Audio & Subtitles").font(.zed(16, .bold))
                        Text(title).font(.zed(11)).foregroundStyle(Palette.textSecondary)
                    }
                }
                CloseToolbar { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Jellyfin's tracks, including subtitles the playing stream doesn't carry yet.
    private func jellyfinTracks(_ stream: JellyfinStream) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Eyebrow(text: "Audio", size: 10.5)
                Spacer()
                if switching { ProgressView().controlSize(.small) }
            }
            .padding(.bottom, 4)
            ForEach(stream.audioTracks, id: \.index) { track in
                Button { onAudio(track) } label: {
                    OptionRow(title: Self.name(track), subtitle: Self.detail(track), selected: stream.audioIndex == track.index) {
                        IconTile(systemImage: "speaker.wave.2", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }
            Eyebrow(text: "Subtitles", size: 10.5).padding(.top, 14).padding(.bottom, 4)
            Button { onSubtitle(nil) } label: {
                OptionRow(title: "Off", selected: stream.subtitleIndex == nil) {
                    IconTile(systemImage: "xmark", tint: Palette.textTertiary, size: 34)
                } trailing: { EmptyView() }
            }
            .buttonStyle(.plain)
            ForEach(stream.subtitleTracks, id: \.index) { track in
                Button { onSubtitle(track) } label: {
                    OptionRow(title: Self.name(track), subtitle: Self.detail(track), selected: stream.subtitleIndex == track.index) {
                        IconTile(systemImage: track.isExternal == true ? "doc.text" : "captions.bubble", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }
            if stream.subtitleTracks.isEmpty {
                Text("No subtitles for this video.").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 8)
            }
        }
        .disabled(switching)
        .padding(20)
    }

    /// "English", or the track's own title ("Director's Commentary").
    static func name(_ track: JellyfinMediaStream) -> String {
        if let title = track.title, !title.isEmpty { return title }
        if let language = track.language, let name = Locale.current.localizedString(forLanguageCode: language) {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return track.displayTitle ?? "Track \(track.index)"
    }

    /// Codec and flags: "AAC · 5.1 · Default", "SUBRIP · External · Forced".
    static func detail(_ track: JellyfinMediaStream) -> String? {
        var parts: [String] = []
        if let codec = track.codec { parts.append(codec.uppercased()) }
        if track.isExternal == true { parts.append("External") }
        if track.isForced == true { parts.append("Forced") }
        if track.isDefault == true { parts.append("Default") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The stream's tracks, selected for real.
    private func streamTracks(_ engine: PlaybackEngine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(text: "Audio", size: 10.5).padding(.bottom, 4)
            if engine.audioOptions.isEmpty {
                Text("This video has one audio track.").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 8)
            }
            ForEach(engine.audioOptions) { option in
                Button { engine.selectAudio(option.id) } label: {
                    OptionRow(title: option.name, subtitle: option.detail, selected: engine.selectedAudio == option.id) {
                        IconTile(systemImage: "speaker.wave.2", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }
            Eyebrow(text: "Subtitles", size: 10.5).padding(.top, 14).padding(.bottom, 4)
            Button { engine.selectSubtitle(nil) } label: {
                OptionRow(title: "Off", selected: engine.selectedSubtitle == nil) {
                    IconTile(systemImage: "xmark", tint: Palette.textTertiary, size: 34)
                } trailing: { EmptyView() }
            }
            .buttonStyle(.plain)
            ForEach(engine.subtitleOptions) { option in
                Button { engine.selectSubtitle(option.id) } label: {
                    OptionRow(title: option.name, subtitle: option.detail, selected: engine.selectedSubtitle == option.id) {
                        IconTile(systemImage: "captions.bubble", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }
            if engine.subtitleOptions.isEmpty {
                Text("No subtitles in this video.").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 8)
            }
        }
        .padding(20)
    }

}

/// AirPlay & Output: the system's own route picker and volume.
struct AirPlaySheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SheetHeader(systemImage: "airplayvideo", title: "AirPlay & Output", subtitle: "Choose where to play")
            HStack {
                Text("Devices").font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                Spacer()
                RoutePicker().frame(width: 44, height: 44)
            }
            VolumeSlider().frame(height: 34)
        }
        .padding(20)
        .padding(.top, 10)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// The device's own volume slider.
struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { MPVolumeView() }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// System AirPlay route picker.
struct RoutePicker: UIViewRepresentable {
    var video = true
    var tint: UIColor? = nil

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = video
        if let tint { view.tintColor = tint }
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Chapter list for films (design 16a Chapters panel).
struct ChaptersSheet: View {
    var chapters: [Chapter]
    var duration: TimeInterval
    var onSelect: (TimeInterval) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    if chapters.isEmpty {
                        Text("This video has no chapters.").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 8)
                    }
                    ForEach(chapters) { chapter in
                        Button {
                            onSelect(chapter.fraction * duration)
                            dismiss()
                        } label: {
                            OptionRow(title: chapter.title, subtitle: chapter.time) {
                                RemoteArtwork(url: chapter.artwork, cornerRadius: 8).frame(width: 76, height: 44)
                            } trailing: { EmptyView() }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
