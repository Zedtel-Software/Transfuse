import SwiftUI

/// Retromodern palette (design 11a/12a), derived from one hue so the theme-colour picker
/// recolours it. The default hue reproduces the 2000s satellite-guide navy.
struct RetroPalette {
    var hue: Double

    private func c(_ s: Double, _ b: Double) -> Color { Color(hue: hue / 360, saturation: s, brightness: b) }

    var backgroundTop: Color { c(0.41, 0.44) }
    var backgroundBottom: Color { c(0.5, 0.29) }
    var ovalHighlight: Color { c(0.58, 0.42) }
    var ovalMid: Color { c(0.6, 0.31) }
    var ovalShadow: Color { c(0.62, 0.24) }
    var ovalBorder: Color { c(0.45, 0.53) }
    var headerTop: Color { c(0.56, 0.6) }
    var headerBottom: Color { c(0.64, 0.49) }
    var headerBorder: Color { c(0.43, 0.84) }
    var cellTop: Color { c(0.43, 0.53) }
    var cellBottom: Color { c(0.47, 0.43) }
    var cellBorder: Color { c(0.4, 0.62) }
    var banner: Color { c(0.7, 0.23) }
    var text: Color { c(0.06, 0.98) }
    var subText: Color { c(0.2, 0.88) }
    var dimText: Color { c(0.3, 0.75) }
    var progress: LinearGradient { LinearGradient(colors: [c(0.46, 0.81), c(0.35, 0.93)], startPoint: .leading, endPoint: .trailing) }

    static let gold = Color(hex: 0xFFE27A)
    static let paleTop = Color(hex: 0xEDECF5)
    static let paleBottom = Color(hex: 0xCECCE1)
    static let paleText = Color(hex: 0x1A1840)
    static let paleSub = Color(hex: 0x55506E)

    static var current: RetroPalette { RetroPalette(hue: ThemeSettings.shared.retroHue) }

    static func font(_ size: CGFloat, bold: Bool = true, italic: Bool = false) -> Font {
        let name = switch (bold, italic) {
        case (true, true): "Arial-BoldItalicMT"
        case (true, false): "Arial-BoldMT"
        case (false, true): "Arial-ItalicMT"
        case (false, false): "ArialMT"
        }
        return .custom(name, size: size)
    }
}

/// The oval swoosh with the Zedtel mark.
struct RetroOval: View {
    var palette: RetroPalette

    var body: some View {
        Ellipse()
            .fill(RadialGradient(colors: [palette.ovalHighlight, palette.ovalMid, palette.ovalShadow], center: UnitPoint(x: 0.4, y: 0.2), startRadius: 10, endRadius: 360))
            .overlay(Ellipse().strokeBorder(palette.ovalBorder, lineWidth: 2))
            .overlay(Ellipse().stroke(.white.opacity(0.22), lineWidth: 3).offset(y: 2).mask(Ellipse()))
            .shadow(color: .black.opacity(0.45), radius: 15, y: 8)
    }
}

struct RetroLogo: View {
    var palette: RetroPalette
    var size: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ZedtelLogo(fontSize: size, color: .white, accent: RetroPalette.gold)
                .italic()
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            Text("Live TV").font(RetroPalette.font(size * 0.55, italic: true)).foregroundStyle(palette.subText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Zedtel Live TV")
    }
}

struct PalePill<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(RetroPalette.paleText)
            .padding(.horizontal, 20).padding(.vertical, 8)
            .frame(minWidth: 130)
            .background(LinearGradient(colors: [RetroPalette.paleTop, RetroPalette.paleBottom], startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay(Capsule().strokeBorder(Color(hex: 0x9A94C8), lineWidth: 2))
            .overlay(Capsule().stroke(.white.opacity(0.9), lineWidth: 1).padding(2).mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center)))
            .shadow(color: .black.opacity(0.4), radius: 4, y: 3)
    }
}

/// RECORD / INFO / FAV / PVR colour-button legend.
struct RetroLegend: View {
    var palette: RetroPalette
    var hint: String
    var onRecord: () -> Void = {}
    var onInfo: () -> Void = {}
    var onFav: () -> Void = {}
    var onPVR: () -> Void = {}
    var favorite = false
    var recording = false

    var body: some View {
        HStack(spacing: 16) {
            button(recording ? "STOP REC" : "RECORD", Color(hex: 0xD81F1F), Color(hex: 0xFF8080), onRecord)
            button("INFO", Color(hex: 0x2AA84A), Color(hex: 0x7EE89A), onInfo)
            button(favorite ? "★ FAV" : "FAV", Color(hex: 0xFFCC00), Color(hex: 0xFFF0A0), onFav)
            button("PVR", Color(hex: 0x3B8FE0), Color(hex: 0x9CC8FF), onPVR)
            Spacer(minLength: 8)
            Text(hint).foregroundStyle(palette.dimText).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(RetroPalette.font(12, bold: false))
        .foregroundStyle(palette.subText)
        .padding(.horizontal, 18)
        .frame(height: 40)
        .background(LinearGradient(colors: [palette.headerBottom, palette.banner], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(palette.headerBorder).frame(height: 2) }
    }

    private func button(_ label: String, _ fill: Color, _ border: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle().fill(fill).overlay(Circle().strokeBorder(border, lineWidth: 1)).frame(width: 15, height: 15)
                Text(label).lineLimit(1).fixedSize()
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Guide

/// Retromodern live guide (design 11a): oval banner with info pills, live preview,
/// time header, capsule channel tags and program cells. Tap a row to select it; tap the
/// selected programme to watch.
struct RetroGuideView: View {
    @Environment(AppModel.self) private var model
    @State private var selected = 0
    @State private var favoritesOnly = false
    @State private var info: Channel?
    @State private var showsRecordings = false

    private var palette: RetroPalette { .current }
    private var rows: [Channel] {
        guard favoritesOnly else { return model.liveChannels }
        let keys = Set(model.favorites.map(\.key))
        return model.liveChannels.filter { keys.contains($0.key) }
    }
    private var current: Channel? { rows.indices.contains(selected) ? rows[selected] : rows.first }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 600
            // A phone on its side has no room to stack the banner above the grid.
            let sideways = !compact && geo.size.height < 500
            let playing = current.flatMap { $0.streamURL == nil && $0.serverID == nil ? nil : $0 }
            VStack(spacing: 0) {
                if sideways {
                    HStack(alignment: .top, spacing: 0) {
                        if let current {
                            VStack(spacing: 6) {
                                // Leaves room for the bar below it and the legend.
                                if let playing { preview(playing).frame(maxHeight: max(geo.size.height - 100, 80)) }
                                nowBar(current)
                            }
                            .frame(width: geo.size.width * 0.4)
                        }
                        listing(compact: true)
                    }
                } else {
                    if compact, let playing {
                        preview(playing)
                        nowBar(playing).padding(.vertical, 6)
                    } else {
                        banner(compact: compact).frame(height: compact ? 190 : 288)
                    }
                    listing(compact: compact)
                }
                RetroLegend(palette: palette, hint: compact || sideways ? "" : "Tap a row to choose · tap a show to watch",
                            onRecord: { record() },
                            onInfo: { info = current },
                            onFav: { if let current { model.toggleFavorite(current) } },
                            onPVR: { showsRecordings = true },
                            favorite: current.map { model.isFavorite($0) } ?? false)
            }
            .background(LinearGradient(colors: [palette.backgroundTop, palette.backgroundBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
        .environment(\.colorScheme, .dark)
        .sheet(item: $info) { channel in NavigationStack { ProgramInfoView(channel: channel) } }
        .sheet(isPresented: $showsRecordings) { NavigationStack { DVRView() } }
    }

    private func preview(_ channel: Channel) -> some View {
        GuidePreview(channel: channel).aspectRatio(16 / 9, contentMode: .fit).padding(.horizontal, 10)
    }

    private func listing(compact: Bool) -> some View {
        VStack(spacing: 0) {
            timeHeader(compact: compact)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        guideRow(row, index: index, compact: compact)
                    }
                }
                .padding(4)
            }
        }
    }

    /// What's on the chosen channel, in two lines.
    private func nowBar(_ channel: Channel) -> some View {
        HStack(spacing: 10) {
            Text(channel.number).font(RetroPalette.font(20)).foregroundStyle(RetroPalette.gold)
            VStack(alignment: .leading, spacing: 1) {
                Text(channel.now?.title ?? channel.name).font(RetroPalette.font(15)).foregroundStyle(.white).lineLimit(1)
                Text([channel.name, channel.now?.time].compactMap { $0 }.joined(separator: " · "))
                    .font(RetroPalette.font(11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { favoritesOnly.toggle() } label: {
                Text(favoritesOnly ? "★ Favourites" : "All channels").font(RetroPalette.font(11)).foregroundStyle(RetroPalette.gold)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
    }

    private func banner(compact: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [palette.backgroundTop, palette.backgroundBottom], startPoint: .top, endPoint: .bottom)
                    .overlay {
                        if let current {
                            if (current.streamURL != nil || current.serverID != nil) && !compact {
                                GuidePreview(channel: current).aspectRatio(16 / 9, contentMode: .fit).padding(14)
                            } else {
                                ChannelTile(channel: current, size: compact ? 90 : 150)
                            }
                        }
                    }
                    .frame(width: geo.size.width * 0.52)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .overlay(alignment: .topTrailing) {
                        Text("● LIVE").font(RetroPalette.font(12)).foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Color(hex: 0xD81F1F), in: RoundedRectangle(cornerRadius: 3))
                            .padding(12)
                    }
                LinearGradient(colors: [palette.banner, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * 0.12)
                    .offset(x: geo.size.width * 0.44)
                RetroOval(palette: palette)
                    .frame(width: compact ? geo.size.width * 0.95 : 660, height: geo.size.height * 0.86)
                    .offset(x: compact ? -geo.size.width * 0.25 : -120, y: geo.size.height * 0.07)
                RetroLogo(palette: palette, size: compact ? 18 : 24)
                    .offset(x: compact ? 20 : 56, y: geo.size.height * 0.42)
                VStack(spacing: compact ? 8 : 14) {
                    PalePill {
                        VStack(spacing: 1) {
                            Text(Date.now, format: .dateTime.weekday().day().month()).font(RetroPalette.font(compact ? 13 : 16))
                            Text(Date.now, format: .dateTime.hour().minute()).font(RetroPalette.font(compact ? 13 : 16))
                        }
                    }
                    Button { favoritesOnly.toggle() } label: {
                        PalePill {
                            VStack(spacing: 1) {
                                Text("Fav List:").font(RetroPalette.font(compact ? 11 : 14))
                                Text(favoritesOnly ? "Favourites" : "All Chan").font(RetroPalette.font(compact ? 13 : 16)).foregroundStyle(Color(hex: 0x2A2670))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    PalePill {
                        HStack(spacing: 14) {
                            Button { step(-1) } label: { Text("‹").foregroundStyle(Color(hex: 0x6A64A0)) }.accessibilityLabel("Previous channel")
                            Text(current?.number ?? "").font(RetroPalette.font(compact ? 15 : 18))
                            Button { step(1) } label: { Text("›").foregroundStyle(Color(hex: 0x6A64A0)) }.accessibilityLabel("Next channel")
                        }
                        .font(RetroPalette.font(compact ? 15 : 18))
                        .buttonStyle(.plain)
                    }
                }
                .offset(x: compact ? geo.size.width * 0.36 : 300, y: compact ? 14 : 34)
                .scaleEffect(compact ? 0.92 : 1, anchor: .topLeading)
            }
            .clipped()
        }
    }

    private func timeHeader(compact: Bool) -> some View {
        HStack(spacing: 0) {
            Text(Date.now, format: .dateTime.weekday().day().month()).foregroundStyle(RetroPalette.gold).frame(width: compact ? 104 : 150, alignment: .leading).padding(.leading, 14)
            ForEach(Array(model.guideTimes.prefix(compact ? 2 : 3).enumerated()), id: \.offset) { _, time in
                Text(time)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 14)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) { Rectangle().fill(palette.cellBorder).frame(width: 1) }
            }
        }
        .font(RetroPalette.font(14))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 0, y: 1)
        .frame(height: 36)
        .background(LinearGradient(colors: [palette.headerTop, palette.headerBottom], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(palette.headerBorder).frame(height: 2) }
        .overlay(alignment: .bottom) { Rectangle().fill(palette.banner).frame(height: 2) }
    }

    private func guideRow(_ row: Channel, index: Int, compact: Bool) -> some View {
        let isSelected = index == selected
        return HStack(spacing: 4) {
            Button {
                RetroSound.blip.play()
                withAnimation(.snappy) { selected = index }
            } label: {
                HStack(spacing: 9) {
                    VStack(spacing: 0) {
                        Text(row.number).font(RetroPalette.font(17)).foregroundStyle(Color(hex: 0x1A1830))
                        HStack(spacing: 3) {
                            ChannelKindIcon(channel: row, size: 11)
                            Text(row.initials).font(RetroPalette.font(10))
                        }
                        .foregroundStyle(RetroPalette.paleSub)
                    }
                    Spacer(minLength: 0)
                    Text("›").font(RetroPalette.font(16)).foregroundStyle(Color(hex: 0x7A75A0))
                }
                .padding(.leading, 12).padding(.trailing, 8)
                .frame(width: compact ? 100 : 146)
                .frame(maxHeight: .infinity)
                .background(LinearGradient(colors: [Color(hex: 0xE6E6F0), Color(hex: 0xC4C4DA)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 2, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Channel \(row.label)")

            GeometryReader { geo in
                let total = row.programmes.reduce(0) { $0 + $1.weight }
                let gaps = CGFloat(row.programmes.count - 1) * 4
                HStack(spacing: 4) {
                    ForEach(row.programmes) { cell in
                        programmeCell(cell, row: row, index: index, isSelected: isSelected, compact: compact)
                            .frame(width: max(0, (geo.size.width - gaps) * cell.weight / total))
                    }
                }
            }
        }
        .frame(height: 58)
    }

    private func programmeCell(_ cell: Programme, row: Channel, index: Int, isSelected: Bool, compact: Bool) -> some View {
        Button {
            if isSelected {
                RetroSound.chime.play()
                model.watchLive(row)
            } else {
                RetroSound.blip.play()
                withAnimation(.snappy) { selected = index }
            }
        } label: {
            Text(cell.title)
                .font(RetroPalette.font(14, bold: true))
                .lineLimit(compact ? 2 : 1)
                .multilineTextAlignment(.center)
                .foregroundStyle(isSelected ? Color(hex: 0x1A1830) : Color(hex: 0xEEF0FF))
                .padding(.horizontal, compact ? 6 : 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    LinearGradient(colors: isSelected ? [Color(hex: 0xE4E3EE), Color(hex: 0xC2C0D6)] : [palette.cellTop, palette.cellBottom], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isSelected ? Color(hex: 0xF2F1F8) : palette.cellBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityHint(isSelected ? "Watch live" : "Select channel")
    }

    private func step(_ delta: Int) {
        guard !rows.isEmpty else { return }
        RetroSound.blip.play()
        withAnimation(.snappy) { selected = (selected + delta + rows.count) % rows.count }
    }

    private func record() {
        guard let twin = model.diffuseTwin(current), let programme = twin.now, programme.serverID != nil else {
            model.liveError = model.server.isConnected ? "Diffuse has no guide entry for this channel right now." : "Recording needs a Diffuse server."
            return
        }
        Task {
            do { try await model.server.record(programme, on: twin) } catch { model.liveError = error.localizedDescription }
        }
    }
}

// MARK: - Live player

/// Retromodern live player (design 11a + 12a rework): channel flag, channel-surf lower
/// third, oval banner with the programme, Now/Next on the lower right above the
/// scrobbler, REW to start (Time Warp) and the colour-button legend.
struct RetroLivePlayer: View {
    var video: PlayableVideo
    @Binding var position: TimeInterval
    @Binding var isPlaying: Bool
    @Binding var shown: Bool
    var liveEdge: TimeInterval
    var engine: PlaybackEngine?
    var pip: PictureInPicture
    var onChannel: (Int) -> Void
    var onClose: () -> Void

    @Environment(AppModel.self) private var model
    @State private var info: Channel?
    @State private var showsRecordings = false
    @State private var showsBatteries = false

    private var palette: RetroPalette { .current }
    private var surf: [Channel] { model.liveChannels }
    private var channel: Channel? {
        surf.first { $0.key == video.channelKey }
    }
    private var title: String { model.showing(video).title }
    private var flagNumber: String { channel?.number ?? "" }
    private var flagCall: String { channel?.initials ?? "" }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 600
            let small = compact || geo.size.height < 500
            ZStack(alignment: .bottom) {
                Group {
                    if let engine { PlayerLayerView(player: engine.player, pip: pip) } else { Color.black }
                }
                .ignoresSafeArea()
                .overlay {
                    PlayerGestureLayer(isLive: true, position: position, limit: liveEdge,
                                       onScrub: { position = $0 },
                                       onTap: { withAnimation(.easeInOut(duration: 0.2)) { shown.toggle() } },
                                       onSkip: { position = min(max(position + $0, 0), liveEdge) },
                                       onChannel: onChannel)
                }

                LinearGradient(stops: [.init(color: palette.banner, location: 0), .init(color: palette.banner.opacity(0.92), location: 0.3), .init(color: .clear, location: 0.6)], startPoint: .bottom, endPoint: .top)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .opacity(shown ? 1 : 0)

                VStack(spacing: 0) {
                    HStack(alignment: .top) {
                        flag
                        Spacer()
                        retroButton(isPlaying ? "PAUSE" : "PLAY") { isPlaying.toggle() }
                        if pip.isSupported { retroButton("PIP") { pip.toggle() } }
                        retroButton("EXIT", action: onClose).accessibilityLabel("Close player")
                    }
                    .padding(20)
                    .padding(.bottom, 12)
                    .overlay(alignment: .bottomTrailing) {
                        Button { showsBatteries = true } label: {
                            PlayerStatus(font: RetroPalette.font(12)).frame(height: 30).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 24)
                    }
                    Spacer()
                    if small {
                        slimBanner
                    } else {
                        channelSurf
                        infoBanner(compact: false)
                    }
                    RetroLegend(palette: palette, hint: small ? "Swipe: channel" : "◀ REW to start  ·  ▶❚❚ PLAY/PAUSE  ·  CH ▲▼",
                                onRecord: { model.toggleRecording(video) },
                                onInfo: { info = channel },
                                onFav: { if let channel { model.toggleFavorite(channel) } },
                                onPVR: { showsRecordings = true },
                                favorite: channel.map { model.isFavorite($0) } ?? false,
                                recording: model.isRecording(video))
                }
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
            }
        }
        .environment(\.colorScheme, .dark)
        .sheet(item: $info) { channel in NavigationStack { ProgramInfoView(channel: channel) } }
        .sheet(isPresented: $showsRecordings) { NavigationStack { DVRView() } }
        .sheet(isPresented: $showsBatteries) { BatteriesSheet() }
    }

    private func startOver() {
        Task { if await !model.startOver(video) { position = 0 } }
    }

    private var isBehindLive: Bool { liveEdge - position > 8 }

    private var slimBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(RetroPalette.font(19)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 8)
                if let next = channel?.next {
                    Text("Next: \(next.title)").font(RetroPalette.font(11, bold: false)).foregroundStyle(palette.subText).lineLimit(1)
                }
            }
            HStack(spacing: 10) {
                Text(channel?.now?.time ?? "").font(RetroPalette.font(11, bold: false)).monospacedDigit()
                ProgressView(value: elapsed).tint(RetroPalette.gold)
                Button("Start over") { startOver() }
                    .font(RetroPalette.font(12)).foregroundStyle(RetroPalette.gold).buttonStyle(.plain)
                if isBehindLive {
                    Button("Jump to live") { position = liveEdge }
                        .font(RetroPalette.font(12)).foregroundStyle(RetroPalette.gold).buttonStyle(.plain)
                }
            }
            .foregroundStyle(palette.subText)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    private func retroButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(RetroPalette.font(13)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 40)
                .background(LinearGradient(colors: [palette.ovalHighlight, palette.ovalShadow], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.ovalBorder, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// How far through the programme it is, from the guide.
    private var elapsed: Double { min(max(channel?.progress ?? 0, 0), 1) }

    private var flag: some View {
        HStack(spacing: 9) {
            VStack(spacing: 0) {
                Text(flagNumber).font(RetroPalette.font(18)).foregroundStyle(.white)
                Text(flagCall).font(RetroPalette.font(10)).foregroundStyle(palette.subText)
            }
            HStack(spacing: 5) {
                Circle().fill(.white).frame(width: 5, height: 5)
                Text("LIVE").font(RetroPalette.font(11))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color(hex: 0xD81F1F), in: RoundedRectangle(cornerRadius: 5))
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7)
        .background(LinearGradient(colors: [palette.ovalHighlight, palette.ovalShadow], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(palette.ovalBorder, lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 8, y: 6)
    }

    private var channelSurf: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("CHANNEL SURF · CH ▲▼", systemImage: "arrow.down")
                .font(RetroPalette.font(11)).tracking(1)
                .foregroundStyle(palette.subText)
                .padding(.leading, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(surf) { channel in
                        let on = channel.key == video.channelKey
                        Button {
                            RetroSound.chime.play()
                            model.watchLive(channel)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(spacing: 0) {
                                    Text(channel.number).font(RetroPalette.font(16))
                                    Text(channel.initials).font(RetroPalette.font(9)).foregroundStyle(on ? Color(hex: 0x4A4770) : palette.dimText)
                                }
                                .frame(width: 40)
                                Text(channel.now?.title ?? channel.name).font(RetroPalette.font(13)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(on ? Color(hex: 0x1A1830) : palette.text)
                            .padding(.horizontal, 11).padding(.vertical, 8)
                            .frame(width: 216)
                            .background(
                                LinearGradient(colors: on ? [Color(hex: 0xE4E3EE), Color(hex: 0xC2C0D6)] : [palette.ovalMid.opacity(0.85), palette.ovalShadow.opacity(0.85)], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 11)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(on ? Color(hex: 0xF2F1F8) : palette.ovalBorder, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
        .padding(.vertical, 8)
        .background(LinearGradient(colors: [palette.banner.opacity(0), palette.banner.opacity(0.7)], startPoint: .top, endPoint: .bottom))
    }

    private func infoBanner(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 16) {
                ZStack(alignment: .leading) {
                    if !compact {
                        RetroOval(palette: palette)
                            .frame(width: 470, height: 168)
                            .offset(x: -130)
                    }
                    VStack(alignment: .leading, spacing: compact ? 6 : 14) {
                        RetroLogo(palette: palette, size: compact ? 15 : 20)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(flagNumber) \(flagCall)  \(Text(channel?.category.uppercased() ?? "").font(RetroPalette.font(11, bold: false)).foregroundStyle(palette.dimText))")
                                .font(RetroPalette.font(13)).foregroundStyle(palette.subText)
                            Text(title).font(RetroPalette.font(compact ? 24 : 32)).foregroundStyle(.white).lineLimit(1)
                                .shadow(color: .black.opacity(0.6), radius: 2, y: 2)
                        }
                    }
                    .padding(.leading, compact ? 18 : 52)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !compact { nowNext.frame(width: 340) }
            }
            if compact { nowNext.padding(.horizontal, 18) }

            HStack(spacing: 14) {
                Text(video.programmeStart ?? "").font(RetroPalette.font(11, bold: false)).monospacedDigit()
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(palette.progress).frame(width: geo.size.width * elapsed)
                    }
                    .overlay(Capsule().strokeBorder(palette.ovalBorder, lineWidth: 1))
                }
                .frame(height: 8)
                if isBehindLive {
                    Button("Jump to live") { position = liveEdge }
                        .font(RetroPalette.font(12)).foregroundStyle(RetroPalette.gold).buttonStyle(.plain)
                } else {
                    Text("LIVE").font(RetroPalette.font(11, bold: false))
                }
                Button { position = 0 } label: {
                    Label("REW to start", systemImage: "clock.arrow.circlepath")
                        .font(RetroPalette.font(12))
                        .foregroundStyle(RetroPalette.gold)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(LinearGradient(colors: [palette.ovalMid, palette.ovalShadow], startPoint: .top, endPoint: .bottom), in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.headerBorder, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(palette.subText)
            .padding(.leading, compact ? 18 : 52)
            .padding(.trailing, 24)
            .padding(.bottom, 10)
        }
    }

    private var nowNext: some View {
        VStack(spacing: 7) {
            nowNextRow(label: "● NOW", labelColor: RetroPalette.gold, title: title, time: channel?.now?.time ?? "", strong: true)
            if let next = channel?.next {
                nowNextRow(label: "NEXT ▸", labelColor: palette.dimText, title: next.title, time: next.time, strong: false)
                    .opacity(0.85)
            }
        }
    }

    private func nowNextRow(label: String, labelColor: Color, title: String, time: String, strong: Bool) -> some View {
        HStack(spacing: 10) {
            ArtPlaceholder(cornerRadius: 6, hue: palette.hue).frame(width: 64, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(RetroPalette.font(10)).tracking(1).foregroundStyle(labelColor)
                Text(title).font(RetroPalette.font(14)).lineLimit(1).foregroundStyle(strong ? .white : palette.text)
            }
            Spacer(minLength: 0)
            Text(time).font(RetroPalette.font(11, bold: false)).monospacedDigit().foregroundStyle(palette.subText)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(.white.opacity(strong ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(strong ? 0.12 : 0.08), lineWidth: 1))
    }
}
