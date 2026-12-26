import SwiftUI

/// iPhone remote for Transfuse on Apple TV (design 14a–16a). Controls the app's own features
/// rather than mimicking a Siri Remote: Live TV mode (channel keypad + favourites) and
/// Movie mode (scrubber + chapters), each with feature panels that open as sheets.
struct RemoteView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case live = "Live TV", movie = "Movie"
        var id: Self { self }
    }

    enum Panel: String, Identifiable {
        case guide = "Live Guide", timeWarp = "Time Warp", record = "Record to DVR", audio = "Audio & Subtitles"
        case sleep = "Sleep Timer", info = "Program Info", chapters = "Chapters", speed = "Playback Speed", skip = "Skip Intro"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .live
    @State private var entry = ""
    @State private var tunedChannel = "02 · Apex One"
    @State private var panel: Panel?
    @State private var position: Double = 2678
    @State private var isPlaying = true

    private let duration: Double = 7080

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 22)
            .padding(.top, 6)

            ScrollView {
                VStack(spacing: 16) {
                    switch mode {
                    case .live: liveControls
                    case .movie: movieControls
                    }
                    featureGrid
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .sheet(item: $panel) { panel in
            RemotePanelSheet(panel: panel, tunedChannel: tunedChannel) { channel in
                tunedChannel = channel
            }
        }
        .sensoryFeedback(.selection, trigger: entry)
    }

    private var header: some View {
        HStack {
            GlassCircleButton(systemImage: "chevron.down", size: 36, label: "Close remote") { dismiss() }
            Spacer()
            VStack(spacing: 1) {
                HStack(spacing: 7) {
                    Circle().fill(Palette.success).frame(width: 7, height: 7)
                    Text("Living Room").font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                }
                Text(mode == .live ? "Watching \(tunedChannel)" : "Apple TV 4K · Neon Harvest")
                    .font(.zed(11.5)).foregroundStyle(Palette.textTertiary)
            }
            Spacer()
            Menu {
                Button("Living Room · Apple TV 4K") {}
                Button("Bedroom · Apple TV HD") {}
            } label: {
                Image(systemName: "appletv").font(.system(size: 14, weight: .semibold)).frame(width: 36, height: 36)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Choose Apple TV")
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    // MARK: Live TV

    private var liveControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Eyebrow(text: "Enter channel", size: 10.5)
                    Spacer()
                    if !entry.isEmpty { Text("Tuning…").font(.zed(12, .semibold)).foregroundStyle(Palette.accent) }
                }
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { i in
                        Text(i < entry.count ? String(Array(entry)[i]) : "")
                            .font(.zed(26, .bold)).monospacedDigit()
                            .foregroundStyle(Palette.textPrimary)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(entry.isEmpty ? "No channel entered" : "Channel \(entry)")
            }

            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: "Favorites", size: 10.5)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(model.favorites) { fav in
                            Button { tunedChannel = "\(fav.number) · \(fav.name)" } label: {
                                VStack(spacing: 6) {
                                    LetterTile(letter: fav.number, hue: fav.hue, size: 52)
                                    Text(fav.name).font(.zed(11)).lineLimit(1).foregroundStyle(Palette.textSecondary).frame(width: 56)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Tune to \(fav.name)")
                        }
                    }
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "CLR", "0", "GO"], id: \.self) { key in
                    Button { press(key) } label: {
                        Text(key)
                            .font(.zed(20, .semibold))
                            .foregroundStyle(key == "GO" ? Palette.primaryButtonText : (key == "CLR" ? Palette.textSecondary : Palette.textPrimary))
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(key == "GO" ? Palette.primaryButtonFill : (key == "CLR" ? Palette.surface.opacity(0.6) : Palette.surface), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                channelButton("chevron.up", "CH ▲") { stepChannel(1) }
                channelButton("chevron.down", "CH ▼") { stepChannel(-1) }
                Button { panel = .guide } label: {
                    Label("Guide", systemImage: "list.bullet.rectangle")
                        .font(.zed(14, .semibold))
                        .frame(maxWidth: .infinity).frame(height: 48)
                }
                .buttonStyle(.glass)
            }
        }
    }

    private func channelButton(_ systemImage: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .labelStyle(.titleOnly)
                .font(.zed(14, .bold))
                .frame(maxWidth: .infinity).frame(height: 48)
        }
        .buttonStyle(.glass)
    }

    private func press(_ key: String) {
        switch key {
        case "CLR": entry = ""
        case "GO":
            if let channel = MockData.lineup.first(where: { $0.number == entry || $0.number == "0" + entry }) {
                tunedChannel = "\(channel.number) · \(channel.name)"
            }
            entry = ""
        default:
            if entry.count < 4 { entry.append(key) }
        }
    }

    private func stepChannel(_ delta: Int) {
        let list = MockData.lineup
        let index = list.firstIndex { tunedChannel.hasPrefix($0.number) } ?? 0
        let next = list[(index + delta + list.count) % list.count]
        tunedChannel = "\(next.number) · \(next.name)"
    }

    // MARK: Movie

    private var movieControls: some View {
        VStack(spacing: 18) {
            HStack(spacing: 13) {
                ArtPlaceholder(cornerRadius: 10).frame(width: 60, height: 90)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Neon Harvest").font(.zed(18, .bold)).foregroundStyle(Palette.textPrimary)
                    Text("Chapter 3 · Borrowed Light").font(.zed(13)).foregroundStyle(Palette.textSecondary)
                    HStack(spacing: 6) { FormatChip(text: "4K"); FormatChip(text: "Dolby Vision") }.padding(.top, 4)
                }
                Spacer()
            }
            .padding(13)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(spacing: 8) {
                Slider(value: $position, in: 0...duration).tint(Palette.accent)
                HStack {
                    Text(position.clock)
                    Spacer()
                    Text("-" + (duration - position).clock)
                }
                .font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
            }

            HStack(spacing: 40) {
                Button { position = max(position - 10, 0) } label: { Image(systemName: "gobackward.10").font(.system(size: 30)) }
                    .accessibilityLabel("Back 10 seconds")
                Button { isPlaying.toggle() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Palette.primaryButtonText)
                        .frame(width: 74, height: 74)
                        .background(Palette.primaryButtonFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                Button { position = min(position + 30, duration) } label: { Image(systemName: "goforward.30").font(.system(size: 30)) }
                    .accessibilityLabel("Forward 30 seconds")
            }
            .foregroundStyle(Palette.textPrimary)
        }
    }

    // MARK: Features

    private var featureGrid: some View {
        let items: [(Panel, String, Bool)] = mode == .live
            ? [(.guide, "list.bullet.rectangle", false), (.timeWarp, "clock.arrow.circlepath", true), (.record, "record.circle", false),
               (.audio, "captions.bubble", false), (.sleep, "moon.zzz", false), (.info, "info.circle", false)]
            : [(.chapters, "list.number", false), (.audio, "captions.bubble", false), (.speed, "gauge.with.dots.needle.67percent", false),
               (.sleep, "moon.zzz", false), (.skip, "forward.end", true), (.info, "info.circle", false)]

        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(items, id: \.0) { item in
                Button { panel = item.0 } label: {
                    VStack(spacing: 6) {
                        Image(systemName: item.1).font(.system(size: 20))
                            .foregroundStyle(item.0 == .record ? Palette.live : (item.2 ? Palette.accent : Palette.textPrimary.opacity(0.8)))
                        Text(shortName(item.0)).font(.zed(11.5, .semibold))
                            .foregroundStyle(item.2 ? Palette.accent : Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity).frame(height: 64)
                    .background(item.2 ? Palette.accent.opacity(0.14) : Palette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(item.2 ? Palette.accent.opacity(0.5) : Palette.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func shortName(_ panel: Panel) -> String {
        switch panel {
        case .guide: "Guide"
        case .record: "Record"
        case .audio: "Audio & Subs"
        case .info: "Info"
        case .speed: "Speed"
        default: panel.rawValue
        }
    }
}

/// Feature panels opened from the remote (design 15a/16a).
struct RemotePanelSheet: View {
    var panel: RemoteView.Panel
    var tunedChannel: String
    var onTune: (String) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var audio = "English 5.1"
    @State private var subtitle = "Off"
    @State private var recordChoice = "Record this episode"
    @State private var speed = "1×"
    @State private var skipIntro = true
    @State private var skipRecap = true
    @State private var skipCredits = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 9) { content }
                    .padding(22)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle(panel.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .audio:
            Eyebrow(text: "Audio track", size: 10.5)
            ForEach([("English 5.1", "Dolby Digital+"), ("English (Stereo)", "AAC"), ("Français", "AAC")], id: \.0) { track in
                Button { audio = track.0 } label: { OptionRow(title: track.0, subtitle: track.1, selected: audio == track.0) }
                    .buttonStyle(.plain)
            }
            Eyebrow(text: "Subtitles", size: 10.5).padding(.top, 12)
            FlowLayout(spacing: 8) {
                ForEach(["Off", "English CC", "Français", "OpenSubtitles…"], id: \.self) { s in
                    ChoiceChip(title: s, selected: subtitle == s) { subtitle = s }
                }
            }
        case .timeWarp:
            Text("Rewind live TV to the start of the current program. You're 47 minutes in.")
                .font(.zed(14)).foregroundStyle(Palette.textSecondary)
            HStack(spacing: 12) {
                Text("8:00").font(.zCaption)
                ProgressTrack(value: 0.62, height: 8, tint: Palette.highlight)
                Text("now").font(.zCaption)
            }
            .foregroundStyle(Palette.textSecondary)
            .padding(.vertical, 10)
            HStack(spacing: 10) {
                WideButton(title: "Restart Program", systemImage: "backward.end", tint: Palette.Zedtel.gold) { dismiss() }
                WideButton(title: "-30s", prominent: false) {}.frame(width: 110)
            }
        case .record:
            HStack(spacing: 11) {
                Circle().fill(Palette.live).frame(width: 12, height: 12)
                Text("Midnight Frequency · 8:00–9:15").font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
            }
            .padding(.bottom, 8)
            ForEach(["Record this episode", "Record entire series"], id: \.self) { choice in
                Button {
                    recordChoice = choice
                    if choice.contains("series") { model.recordingSeries.insert("Midnight Frequency") }
                } label: { OptionRow(title: choice, selected: recordChoice == choice, tint: Palette.live) }
                    .buttonStyle(.plain)
            }
            OptionRow(title: "Save to") { EmptyView() } trailing: {
                Text("Transfuse Server ›").font(.zed(13)).foregroundStyle(Palette.textSecondary)
            }
        case .sleep:
            Text("Stop playback after a set time. Progress won't be saved while you sleep.")
                .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                .padding(.bottom, 8)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                ForEach(["15 min", "30 min", "45 min", "1 hour", "End of show", "Off"], id: \.self) { option in
                    Button {
                        switch option {
                        case "Off": model.sleep.cancel()
                        case "End of show": model.sleep.start(.endOfEpisode, episodeRemaining: 1680)
                        case "1 hour": model.sleep.start(.minutes(60), episodeRemaining: 1680)
                        default: model.sleep.start(.minutes(Int(option.prefix(2)) ?? 30), episodeRemaining: 1680)
                        }
                    } label: {
                        Text(option)
                            .font(.zed(15, .semibold))
                            .frame(maxWidth: .infinity).frame(height: 56)
                            .foregroundStyle(isSleepSelected(option) ? Palette.accent : Palette.textPrimary)
                            .background(isSleepSelected(option) ? Palette.accent.opacity(0.16) : Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isSleepSelected(option) ? Palette.accent.opacity(0.5) : Palette.stroke, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        case .guide:
            ForEach(model.favorites) { fav in
                Button {
                    onTune("\(fav.number) · \(fav.name)")
                    dismiss()
                } label: {
                    HStack(spacing: 13) {
                        LetterTile(letter: fav.number, hue: fav.hue, size: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(fav.name).font(.zed(14, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text("Now playing · Live").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle().fill(Palette.live).frame(width: 6, height: 6)
                            Text("LIVE").font(.zed(11, .bold)).foregroundStyle(Palette.live)
                        }
                    }
                    .padding(.vertical, 11)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        case .info:
            ArtPlaceholder(cornerRadius: 14).frame(height: 150)
            Text("Midnight Frequency").font(.zed(20, .bold)).foregroundStyle(Palette.textPrimary).padding(.top, 8)
            Text("\(tunedChannel) · Drama · 8:00–9:15 · TV-14").font(.zed(13)).foregroundStyle(Palette.textSecondary)
            Text(MockData.featuredLiveSynopsis).font(.zed(14)).lineSpacing(4).foregroundStyle(Palette.textSecondary).padding(.top, 6)
        case .chapters:
            ForEach(MockData.vodChapters) { chapter in
                OptionRow(title: chapter.title, subtitle: chapter.time, selected: chapter.title == "Borrowed Light") {
                    ArtPlaceholder(cornerRadius: 8).frame(width: 76, height: 44)
                } trailing: {
                    if chapter.title == "Borrowed Light" { OutlineTag(text: "NOW") }
                }
            }
        case .speed:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                ForEach(["0.5×", "0.75×", "1×", "1.25×", "1.5×", "2×"], id: \.self) { s in
                    ChoiceChip(title: s, selected: speed == s) { speed = s }
                }
            }
        case .skip:
            Toggle("Skip intro", isOn: $skipIntro)
            Toggle("Skip recap", isOn: $skipRecap)
            Toggle("Skip end credits", isOn: $skipCredits)
        }
    }

    private func isSleepSelected(_ option: String) -> Bool {
        switch model.sleep.mode {
        case nil: option == "Off"
        case .endOfEpisode: option == "End of show"
        case .minutes(let m): option == (m == 60 ? "1 hour" : "\(m) min")
        }
    }
}
