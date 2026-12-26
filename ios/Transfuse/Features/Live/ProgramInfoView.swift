import SwiftUI

/// Complete program page (design 17a + 19a): title block, Watch Live / Record Series /
/// Restart, synopsis, cast, episodes with season picker, details table, More Like This.
struct ProgramInfoView: View {
    var channel: Channel

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var season = 3
    @State private var working = false
    @State private var failure: String?

    private var title: String { channel.now?.title ?? channel.name }
    private var server: ServerConnection { model.server }
    /// A channel on the connected Transfuse Server (real guide data, recording on the server).
    private var fromServer: Bool { channel.serverID != nil }
    /// The guide programme on now, when the guide has one.
    private var programme: Programme? { channel.now?.serverID != nil ? channel.now : nil }
    private var seriesRule: ServerSeries? { programme.flatMap { server.series(for: $0, on: channel) } }
    private var episodeRecording: ServerRecording? { programme?.serverID.flatMap { server.recordingForProgramme($0) } }
    private var isRecording: Bool {
        fromServer ? seriesRule != nil : model.recordingSeries.contains(title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeroBackdrop(height: sizeClass == .regular ? 360 : 420) { header }

                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 32) {
                        VStack(alignment: .leading, spacing: 0) {
                            synopsis
                            if !fromServer { castGrid; episodes }
                        }
                        details.frame(width: 320)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 26)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        synopsis
                        if !fromServer { castGrid; episodes }
                        details.padding(.top, 24)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                }

                if !fromServer {
                    Rail(title: "More Like This", tag: "FROM YOUR LIBRARY & THE STORE", items: MockData.moreLikeThis, spacing: 16) { item in
                        SuggestionCard(item: item)
                    }
                    .padding(.top, 28)
                }
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .alert("Transfuse Server", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                LiveBadge()
                Text(channel.label).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                Text(fromServer ? (programme?.time ?? "") : "Now – 9:15 PM").font(.zed(13)).foregroundStyle(Palette.textTertiary)
            }
            .padding(.bottom, 12)
            Text(title).font(.zed(sizeClass == .regular ? 44 : 34, .heavy)).tracking(-1.2).foregroundStyle(Palette.textPrimary)
            FlowLayout(spacing: 10) {
                if fromServer {
                    if let subtitle = programme?.subtitle { Text(subtitle).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary) }
                    if let category = programme?.category { FormatChip(text: category.uppercased()) }
                    if episodeRecording?.status == .recording { OutlineTag(text: "RECORDING", tint: Palette.live) }
                    else if episodeRecording != nil { OutlineTag(text: "WILL RECORD", tint: Palette.live) }
                } else {
                    Text("Season 3 · Episode 1 · “Static Bloom”").font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                    Label("8.7", systemImage: "star.fill").font(.zed(13)).foregroundStyle(Palette.highlight)
                    FormatChip(text: "TV-14")
                    FormatChip(text: "HD")
                    FormatChip(text: "CC")
                }
            }
            .padding(.top, 12)
            FlowLayout(spacing: 11) {
                PrimaryButton(title: "Watch Live") { model.watchLive(channel) }
                Button(action: toggleSeries) {
                    HStack(spacing: 8) {
                        RecordingDot(active: isRecording)
                        Text(isRecording ? "Recording…" : "Record Series")
                    }
                    .font(.zed(15, .semibold))
                    .foregroundStyle(isRecording ? .white : Palette.textPrimary)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .background(isRecording ? Palette.live : Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(working || (fromServer && programme == nil))
                .accessibilityAddTraits(isRecording ? .isSelected : [])
                if fromServer {
                    Button(action: toggleEpisode) {
                        Image(systemName: episodeRecording == nil ? "record.circle" : "record.circle.fill")
                            .font(.system(size: 16, weight: .semibold)).frame(width: 30, height: 30)
                            .foregroundStyle(episodeRecording == nil ? Palette.textPrimary : Palette.live)
                    }
                    .buttonStyle(.glass)
                    .disabled(working || programme == nil)
                    .accessibilityLabel(episodeRecording == nil ? "Record this episode" : "Cancel this recording")
                } else {
                    GlassButton(title: "Restart", systemImage: "backward.end") {
                        var video = MockData.playable(for: channel)
                        video.position = 0
                        model.play(video)
                    }
                    Button {} label: {
                        Image(systemName: "arrow.down.to.line").font(.system(size: 16, weight: .semibold)).frame(width: 30, height: 30)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Download")
                }
            }
            .padding(.top, 20)
            if let id = channel.serverID, !server.exits.isEmpty {
                ExitPicker(selection: server.channels.first { $0.id == id }?.exit, exits: server.exits) { exit in
                    Task {
                        do { try await server.setExit(exit, for: id) } catch { failure = error.localizedDescription }
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    // MARK: Recording

    private func toggleSeries() {
        guard fromServer else {
            withAnimation(.snappy) {
                if isRecording { model.recordingSeries.remove(title) } else { model.recordingSeries.insert(title) }
            }
            return
        }
        guard let programme else { return }
        perform {
            if let rule = seriesRule { try await server.cancelSeries(rule.id) } else { try await server.recordSeries(programme, on: channel) }
        }
    }

    private func toggleEpisode() {
        guard let programme else { return }
        perform {
            if let recording = episodeRecording {
                if recording.status == .recording { try await server.stop(recording.id) } else { try await server.cancel(recording.id) }
            } else {
                do {
                    try await server.record(programme, on: channel)
                } catch let error as ServerError where error.isConflict {
                    throw ServerError(status: 409, message: "\(DVRFormat.allTuners(server.tuners)) already recording then. Resolve it in DVR › Conflicts, or cancel another recording.")
                }
            }
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        working = true
        Task {
            defer { working = false }
            do { try await action() } catch { failure = error.localizedDescription }
        }
    }

    private var synopsis: some View {
        Text(fromServer ? (programme?.synopsis ?? "No description in the guide.") : MockData.programSynopsis)
            .font(.zed(15)).lineSpacing(5)
            .foregroundStyle(Palette.textSecondary)
    }

    private var castGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Cast")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(MockData.cast) { person in
                    HStack(spacing: 12) {
                        Avatar(name: person.name, hue: person.hue, size: 48)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.name).font(.zed(14, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                            Text(person.role).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 24)
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionHeader(title: "Episodes")
                Menu {
                    ForEach(1...3, id: \.self) { n in Button("Season \(n)") { season = n } }
                } label: {
                    HStack(spacing: 6) {
                        Text("Season \(season)")
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    .font(.zed(13, .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.stroke, lineWidth: 1))
                }
            }
            VStack(spacing: 8) {
                ForEach(MockData.episodes) { episode in
                    let live = episode.isLive && season == 3
                    OptionRow(title: "\(episode.number). \(episode.title)", subtitle: episode.duration, selected: live) {
                        ArtPlaceholder(cornerRadius: 8).frame(width: 76, height: 44)
                    } trailing: {
                        if live {
                            HStack(spacing: 5) {
                                Circle().fill(Palette.live).frame(width: 6, height: 6)
                                Text("LIVE").font(.zed(11, .bold)).foregroundStyle(Palette.live)
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 24)
    }

    private var detailRows: [(key: String, value: String)] {
        guard fromServer else { return MockData.programDetails }
        var rows: [(key: String, value: String)] = [("Channel", channel.label)]
        if let programme, let start = programme.start {
            rows.append(("Airs", "\(DVRFormat.when(start)) – \(programme.time.components(separatedBy: " – ").last ?? "")"))
            if let stop = programme.stop { rows.append(("Runtime", DVRFormat.duration(stop.timeIntervalSince(start)))) }
        }
        if let category = programme?.category { rows.append(("Genre", category)) }
        if let subtitle = programme?.subtitle { rows.append(("Episode", subtitle)) }
        if let next = channel.next { rows.append(("Up next", "\(next.title) · \(next.time.components(separatedBy: " – ").first ?? "")")) }
        if let rule = seriesRule { rows.append(("Series rule", "Every \(rule.weekdays.map { Calendar.current.weekdaySymbols[$0] }.formatted()) at \(rule.startLocal)")) }
        return rows
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Details")
            GroupCard {
                ForEach(Array(detailRows.enumerated()), id: \.offset) { index, row in
                    HStack(alignment: .top, spacing: 12) {
                        Text(row.key).foregroundStyle(Palette.textSecondary).frame(width: 120, alignment: .leading)
                        Text(row.value).fontWeight(.medium).foregroundStyle(Palette.textPrimary).frame(maxWidth: .infinity, alignment: .trailing)
                            .multilineTextAlignment(.trailing)
                    }
                    .font(.zed(12.5))
                    .padding(.horizontal, 15).padding(.vertical, 10)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct RecordingDot: View {
    var active: Bool
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(active ? Color.white : Palette.live)
            .frame(width: 10, height: 10)
            .opacity(active && pulse ? 0.45 : 1)
            .onChange(of: active, initial: true) { _, on in
                pulse = false
                if on { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true } }
            }
    }
}

struct SuggestionCard: View {
    var item: Suggestion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder(hue: item.hue)
                .frame(width: 150, height: 214)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(9)
                }
            Text(item.title).font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 9)
            Text(item.offer)
                .font(.zed(11, .semibold))
                .foregroundStyle(item.owned ? Palette.accent : Palette.textSecondary)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(item.owned ? Palette.accent.opacity(0.16) : Palette.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(item.owned ? Palette.accent.opacity(0.45) : Palette.stroke, lineWidth: 1))
                .padding(.top, 6)
        }
        .frame(width: 150, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { ProgramInfoView(channel: MockData.featuredLive) }.environment(AppModel())
}
