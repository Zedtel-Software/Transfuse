import SwiftUI
import AVKit
import UniformTypeIdentifiers

/// Audio & Subtitles (design 10a Subtitles manager): embedded tracks, OpenSubtitles matches,
/// and subtitle files from the device. Without a real stream it shows the design's samples.
struct SubtitlesSheet: View {
    var title: String
    /// A real stream: its own audio and subtitle tracks replace the design's sample lists.
    var engine: PlaybackEngine? = nil
    /// A Jellyfin stream: Jellyfin's own track list, switched through the player.
    var jellyfin: JellyfinStream? = nil
    var switching = false
    var onAudio: (JellyfinMediaStream) -> Void = { _ in }
    var onSubtitle: (JellyfinMediaStream?) -> Void = { _ in }
    /// Real streams: OpenSubtitles results and files the player draws itself.
    var identity: MediaIdentity? = nil
    var external: Binding<ExternalSubtitles?>? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var audio = MockData.audioTracks[0]
    @State private var subtitle: String? = MockData.embeddedSubtitles[0].language
    @State private var downloaded: Set<UUID> = []
    @State private var downloading: UUID?
    @State private var importing = false
    @State private var uploaded: [String] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                if let jellyfin {
                    jellyfinTracks(jellyfin)
                } else if let engine {
                    streamTracks(engine)
                } else {
                    sampleTracks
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
            .fileImporter(isPresented: $importing, allowedContentTypes: subtitleTypes) { result in
                if case .success(let url) = result {
                    uploaded.append(url.lastPathComponent)
                    subtitle = url.lastPathComponent
                }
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

    private var sampleTracks: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(text: "Audio", size: 10.5).padding(.bottom, 4)
            ForEach(MockData.audioTracks, id: \.self) { track in
                Button { audio = track } label: {
                    OptionRow(title: track, selected: audio == track) {
                        IconTile(systemImage: "speaker.wave.2", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }

            Eyebrow(text: "Embedded in file", size: 10.5).padding(.top, 14).padding(.bottom, 4)
            Button { subtitle = nil } label: {
                OptionRow(title: "Off", selected: subtitle == nil) {
                    IconTile(systemImage: "xmark", tint: Palette.textTertiary, size: 34)
                } trailing: { EmptyView() }
            }
            .buttonStyle(.plain)
            ForEach(MockData.embeddedSubtitles) { track in
                Button { subtitle = track.language } label: {
                    OptionRow(title: track.language, subtitle: track.detail, selected: subtitle == track.language) {
                        IconTile(systemImage: "captions.bubble", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }
            ForEach(uploaded, id: \.self) { name in
                Button { subtitle = name } label: {
                    OptionRow(title: name, subtitle: "Uploaded from device", selected: subtitle == name) {
                        IconTile(systemImage: "doc.text", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(.plain)
            }

            HStack {
                Eyebrow(text: "From OpenSubtitles", size: 10.5)
                Spacer()
                Text("\(MockData.onlineSubtitles.count) matches found").font(.zed(11, .semibold)).foregroundStyle(Palette.success)
            }
            .padding(.top, 14).padding(.bottom, 4)
            ForEach(MockData.onlineSubtitles) { sub in
                OptionRow(title: sub.language, subtitle: "by \(sub.uploader) · \(sub.downloads) downloads · \(sub.sync)",
                          selected: subtitle == "\(sub.language) · OpenSubtitles") {
                    IconTile(systemImage: "arrow.down.to.line", tint: Palette.success, size: 34)
                } trailing: {
                    if downloaded.contains(sub.id) {
                        Button("Use") { subtitle = "\(sub.language) · OpenSubtitles" }
                            .buttonStyle(.glass).font(.zed(12.5, .semibold))
                    } else if downloading == sub.id {
                        ProgressView()
                    } else {
                        Button("Download") { download(sub) }
                            .buttonStyle(.glass).font(.zed(12.5, .semibold))
                    }
                }
            }

            HStack(spacing: 13) {
                IconTile(systemImage: "square.and.arrow.up", tint: Palette.textPrimary, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upload from device").font(.zed(14.5, .semibold)).foregroundStyle(Palette.textPrimary)
                    Text(".srt · .ass · .vtt · .sub").font(.zCaption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Button("Choose File") { importing = true }
                    .buttonStyle(.glassProminent)
                    .font(.zed(13, .semibold))
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .padding(.top, 14)
        }
        .padding(20)
    }

    private var subtitleTypes: [UTType] {
        ["srt", "ass", "vtt", "sub"].compactMap { UTType(filenameExtension: $0) } + [.plainText]
    }

    private func download(_ sub: OnlineSubtitle) {
        downloading = sub.id
        Task {
            try? await Task.sleep(for: .seconds(1))
            downloaded.insert(sub.id)
            downloading = nil
            subtitle = "\(sub.language) · OpenSubtitles"
        }
    }
}

/// AirPlay & Output (design 8a). The list mirrors the design; the system route picker
/// underneath does the real switching.
struct AirPlaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var output = "iPhone"
    @State private var volume = 0.62

    private let outputs: [(name: String, detail: String?, systemImage: String)] = [
        ("iPhone", nil, "iphone"),
        ("Living Room", "Apple TV 4K", "appletv"),
        ("Kitchen HomePod", nil, "homepod"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(systemImage: "airplayvideo", title: "AirPlay & Output", subtitle: "Choose where to play")
                .padding(.bottom, 22)

            Eyebrow(text: "Video & Audio", size: 10.5).padding(.bottom, 10)
            GroupCard {
                ForEach(Array(outputs.enumerated()), id: \.offset) { index, item in
                    Button { output = item.name } label: {
                        HStack(spacing: 14) {
                            Image(systemName: item.systemImage).font(.system(size: 19)).frame(width: 24)
                                .foregroundStyle(output == item.name ? Palette.accent : Palette.textPrimary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                                if let detail = item.detail { Text(detail).font(.zCaption).foregroundStyle(Palette.textSecondary) }
                            }
                            Spacer()
                            if output == item.name { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.accent) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .background(output == item.name ? Palette.accent.opacity(0.16) : .clear)
                        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 18)

            Eyebrow(text: "Speakers & Headphones", size: 10.5).padding(.bottom, 10)
            GroupCard {
                HStack(spacing: 14) {
                    Image(systemName: "airpodspro").font(.system(size: 19)).frame(width: 24).foregroundStyle(Palette.textPrimary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("AirPods Pro").font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                        Text("Spatial Audio · 82%").font(.zCaption).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                    Text("Connected").font(.zed(11, .bold)).foregroundStyle(Palette.success)
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
            }
            .padding(.bottom, 20)

            HStack(spacing: 12) {
                Image(systemName: "speaker.fill").foregroundStyle(Palette.textSecondary)
                Slider(value: $volume).tint(Palette.textPrimary)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(Palette.textSecondary)
            }
            .accessibilityElement(children: .contain)

            HStack {
                Text("More devices").font(.zed(13)).foregroundStyle(Palette.textSecondary)
                Spacer()
                RoutePicker().frame(width: 36, height: 36)
            }
            .padding(.top, 16)
        }
        .padding(20)
        .padding(.top, 10)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// System AirPlay route picker.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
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
