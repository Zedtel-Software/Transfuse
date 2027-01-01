import SwiftUI

/// Complete program page (design 17a + 19a): title block, Watch Live / Record Series /
/// Restart, synopsis, cast, episodes with season picker, details table, More Like This.
struct ProgramInfoView: View {
    var channel: Channel

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var working = false
    @State private var failure: String?
    @State private var heroWidth: CGFloat = 0
    /// Beside the text on iPad. 0: the preview goes under the header instead.
    private var previewWidth: CGFloat { sizeClass == .regular ? guidePreviewWidth(in: heroWidth) : 0 }

    /// The channel as the guide has it now; `channel` is how it was when the page opened.
    private var current: Channel { model.liveChannels.first { $0.key == channel.key } ?? channel }
    private var title: String { current.now?.title ?? current.name }
    @State private var warp: TransfuseAPI.TimeWarp?
    /// What has already been on and can still be played, newest first.
    @State private var earlier: [ServerProgramme] = []
    private var server: ServerConnection { model.server }
    /// The guide programme on now, when the guide has one.
    private var recordable: Channel { model.diffuseTwin(current) ?? current }
    private var programme: Programme? { recordable.now?.serverID != nil ? recordable.now : nil }
    /// What's on, from either source (only a server's programme can be recorded).
    private var listing: Programme? { current.now?.start != nil ? current.now : nil }
    private var seriesRule: ServerSeries? { programme.flatMap { server.series(for: $0, on: recordable) } }
    private var episodeRecording: ServerRecording? { programme?.serverID.flatMap { server.recordingForProgramme($0) } }
    private var isRecording: Bool { seriesRule != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero

                // Not before the width is known, or an iPad would show it here for an instant.
                if sizeClass != .regular || (heroWidth > 0 && previewWidth == 0) {
                    GuidePreview(channel: current)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                }

                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 32) {
                        synopsis.frame(maxWidth: .infinity, alignment: .leading)
                        details.frame(width: 320)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 26)
                    earlierList
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        synopsis
                        details.padding(.top, 24)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    earlierList
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task(id: recordable.catchupDays) { await loadEarlier() }
        .alert("Diffuse", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var hero: some View {
        HeroBackdrop(height: sizeClass == .regular ? 360 : 420) {
            header.frame(maxWidth: previewWidth > 0 ? heroWidth - previewWidth - 64 : .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heroWidth = $0 }
        .overlay(alignment: .trailing) {
            if previewWidth > 0 {
                GuidePreview(channel: current)
                    .frame(width: previewWidth, height: previewWidth * 9 / 16)
                    .padding(.trailing, 24)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                LiveBadge()
                Text(current.label).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                Text(listing?.time ?? "").font(.zed(13)).foregroundStyle(Palette.textTertiary)
            }
            .padding(.bottom, 12)
            Text(title).font(.zed(sizeClass == .regular ? 44 : 34, .heavy)).tracking(-1.2).foregroundStyle(Palette.textPrimary)
            FlowLayout(spacing: 10) {
                if let subtitle = listing?.subtitle { Text(subtitle).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary) }
                if let category = listing?.category { FormatChip(text: category.uppercased()) }
                if episodeRecording?.status == .recording { OutlineTag(text: "RECORDING", tint: Palette.live) }
                else if episodeRecording != nil { OutlineTag(text: "WILL RECORD", tint: Palette.live) }
            }
            .padding(.top, 12)
            FlowLayout(spacing: 11) {
                PrimaryButton(title: "Watch Live") { model.watchLive(current) }
                if recordable.catchupDays > 0, let now = listing, let start = now.start {
                    Button { timeWarp(now.title, from: start) } label: {
                        Label("Time Warp to Start", systemImage: "backward.end").font(.zed(15, .semibold))
                    }
                    .buttonStyle(.glass)
                    .disabled(working)
                }
                if recordable.serverID != nil {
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
                    .disabled(working || programme == nil)
                    .accessibilityAddTraits(isRecording ? .isSelected : [])
                    Button(action: toggleEpisode) {
                        Image(systemName: episodeRecording == nil ? "record.circle" : "record.circle.fill")
                            .font(.system(size: 16, weight: .semibold)).frame(width: 30, height: 30)
                            .foregroundStyle(episodeRecording == nil ? Palette.textPrimary : Palette.live)
                    }
                    .buttonStyle(.glass)
                    .disabled(working || programme == nil)
                    .accessibilityLabel(episodeRecording == nil ? "Record this episode" : "Cancel this recording")
                }
            }
            .padding(.top, 20)
            if let id = recordable.serverID, !server.exits.isEmpty {
                ExitPicker(selection: server.channels.first { $0.id == id }?.exit, exits: server.exits) { exit in
                    Task {
                        do { try await server.setExit(exit, for: id) } catch { failure = error.localizedDescription }
                    }
                }
                .padding(.top, 14)
            }
            if let warp, let id = recordable.serverID, !recordable.fromLibrary {
                Picker(selection: Binding(get: { warp.channels[id] ?? 0 }, set: { keepTimeWarp($0, id) })) {
                    Text("Off").tag(0)
                    ForEach([10, 30, 60, 120], id: \.self) { Text("\($0) minutes").tag($0) }
                } label: {
                    Text("Always-on Time Warp")
                }
                .pickerStyle(.menu)
                .padding(.top, 14)
                Text("Diffuse keeps recording this channel so you can rewind to before you tuned in. \(warp.used) of \(warp.tuners) Time Warp tuners in use.")
                    .font(.zCaption).foregroundStyle(Palette.textTertiary)
            }
        }
        .task { warp = await server.timeWarp() }
    }

    private func keepTimeWarp(_ minutes: Int, _ id: String) {
        Task {
            do { warp = try await server.setTimeWarp(minutes, channelID: id) } catch { failure = error.localizedDescription }
        }
    }

    // MARK: Catch-up

    @ViewBuilder private var earlierList: some View {
        if !earlier.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "Time Warp · Earlier on this channel")
                GroupCard {
                    LazyVStack(spacing: 0) {
                        ForEach(earlier) { past in
                            Button { timeWarp(past.title, from: past.start) } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(past.title).font(.zed(13, .semibold)).foregroundStyle(Palette.textPrimary)
                                        Text([DVRFormat.when(past.start), past.subTitle ?? past.episode].compactMap { $0 }.joined(separator: " · "))
                                            .font(.zCaption).foregroundStyle(Palette.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Palette.Zedtel.goldLight)
                                }
                                .padding(.horizontal, 15).padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(working)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
        }
    }

    private func loadEarlier() async {
        let days = recordable.catchupDays
        guard days > 0, let id = recordable.serverID else { earlier = []; return }
        let now = Date.now
        let listed = (try? await server.api?.guide(from: now.addingTimeInterval(-Double(days) * 86400), to: now, channel: id)) ?? []
        earlier = listed.filter { $0.stop <= now && $0.start > now.addingTimeInterval(-Double(days) * 86400) }
            .sorted { $0.start > $1.start }
    }

    private func timeWarp(_ title: String, from start: Date) {
        working = true
        Task {
            defer { working = false }
            // The player and the root show their own alerts; this page needs one too.
            if await !model.timeWarp(current, title: title, from: start) {
                failure = model.liveError ?? "The provider's archive doesn't go back that far."
                model.liveError = nil
            }
        }
    }

    // MARK: Recording

    private func toggleSeries() {
        guard let programme else { return }
        perform {
            if let rule = seriesRule { try await server.cancelSeries(rule.id) } else { try await server.recordSeries(programme, on: recordable) }
        }
    }

    private func toggleEpisode() {
        guard let programme else { return }
        perform {
            if let recording = episodeRecording {
                if recording.status == .recording { try await server.stop(recording.id) } else { try await server.cancel(recording.id) }
            } else {
                do {
                    try await server.record(programme, on: recordable)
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
        Text(listing?.synopsis ?? "No description in the guide.")
            .font(.zed(15)).lineSpacing(5)
            .foregroundStyle(Palette.textSecondary)
    }

    private var detailRows: [(key: String, value: String)] {
        var rows: [(key: String, value: String)] = [("Channel", current.label)]
        if let programme = listing, let start = programme.start {
            rows.append(("Airs", "\(DVRFormat.when(start)) – \(programme.time.components(separatedBy: " – ").last ?? "")"))
            if let stop = programme.stop { rows.append(("Runtime", DVRFormat.duration(stop.timeIntervalSince(start)))) }
        }
        if let category = listing?.category { rows.append(("Genre", category)) }
        if let subtitle = listing?.subtitle { rows.append(("Episode", subtitle)) }
        if let next = current.next { rows.append(("Up next", "\(next.title) · \(next.time.components(separatedBy: " – ").first ?? "")")) }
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
