import SwiftUI

/// DVR — Recordings (design 5a): storage meter, recordings grid, scheduled list.
/// Shows the connected Diffuse; demo content until one is connected.
struct DVRView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showsConflict = false
    @State private var showsProviders = false
    @State private var showsServer = false
    @State private var showsSchedule = false
    @State private var exporting: Recording?
    @State private var editingSeries: ServerSeries?
    @State private var scheduled = MockData.scheduled
    @State private var failure: String?

    private var server: ServerConnection { model.server }
    private var live: Bool { server.isConnected }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 26) {
                        grid
                        scheduledColumn.frame(width: 290)
                    }
                } else {
                    grid
                    scheduledColumn
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .refreshable { await server.refresh() }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("DVR")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if live && !model.isKidsMode {
                        Toggle(isOn: Binding { server.showsEveryone } set: { server.showsEveryone = $0 }) { Label("Everyone's Recordings", systemImage: "person.2") }
                    }
                    Button { showsConflict = true } label: { Label("Conflicts & Storage", systemImage: "exclamationmark.triangle") }
                    Button { showsProviders = true } label: { Label("Recording Storage", systemImage: "externaldrive") }
                    Button { showsServer = true } label: { Label("Diffuse", systemImage: "server.rack") }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("DVR options")
            }
        }
        .sheet(isPresented: $showsConflict) { ConflictSheet() }
        .sheet(isPresented: $showsProviders) { NavigationStack { DVRProvidersView() } }
        .sheet(item: $exporting) { DVRExportSheet(recording: $0) }
        .sheet(isPresented: $showsServer) { ServerConnectView() }
        .sheet(isPresented: $showsSchedule) { ScheduleRecordingSheet() }
        .sheet(item: $editingSeries) { SeriesEditorSheet(series: $0) }
        .alert("Couldn't update the recording", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { failure = error.localizedDescription }
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom) {
                titleBlock
                Spacer()
                meter.frame(width: 260)
            }
            VStack(alignment: .leading, spacing: 14) {
                titleBlock
                meter
            }
        }
    }

    @ViewBuilder private var meter: some View {
        if live, let storage = server.activeStorage, storage.totalBytes > 0 {
            StorageMeter(used: DVRFormat.gigabytes(storage.totalBytes - storage.freeBytes), total: DVRFormat.gigabytes(storage.totalBytes))
        } else if let device = DeviceStorage.current {
            StorageMeter(used: device.used, total: device.total)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("DVR").font(.zed(26, .heavy)).tracking(-0.6).foregroundStyle(Palette.textPrimary)
            if live {
                Text("\(server.name) · \(DVRFormat.tunersBusy(server.busyTuners, of: server.tuners))")
                    .font(.zed(13)).foregroundStyle(Palette.textSecondary)
            } else {
                Button { showsServer = true } label: {
                    HStack(spacing: 6) {
                        Text("Live TV · Recordings").foregroundStyle(Palette.textSecondary)
                        Text(statusNote).foregroundStyle(Palette.accent)
                    }
                    .font(.zed(13))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Why the screen shows demo content.
    private var statusNote: String {
        switch server.state {
        case .connecting: "· Connecting…"
        case .needsPassword: "· Sign in to your server"
        case .offline: "· Server offline"
        default: "· Demo · Connect your server"
        }
    }

    @ViewBuilder private var grid: some View {
        if live {
            liveGrid
        } else {
            demoGrid
        }
    }

    private var liveGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], spacing: 18) {
            ForEach(server.library) { item in
                let match = model.tvdb.match(title: item.title, airDate: item.start)
                let recording = Recording(item, match: match)
                Button {
                    if var video = server.playable(item) {
                        video.identity = match?.identity
                        model.play(video)
                    }
                } label: {
                    RecordingCard(recording: recording, isRecording: item.status == .recording)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if item.status == .recording {
                        Button { perform { try await server.stop(item.id) } } label: { Label("Stop Recording", systemImage: "stop.circle") }
                    } else {
                        Button { exporting = recording } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                    }
                    if !model.isKidsMode {
                        if (item.profile ?? "").isEmpty {
                            Button { perform { try await server.setProfile(model.profileName, for: item.id) } } label: {
                                Label("Only for \(model.profileName)", systemImage: "person")
                            }
                        } else {
                            Button { perform { try await server.setProfile("", for: item.id) } } label: {
                                Label("Share with Everyone", systemImage: "person.2")
                            }
                        }
                    }
                    Button(role: .destructive) { perform { try await server.delete(item.id) } } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        .overlay {
            if server.library.isEmpty {
                ContentUnavailableView("No Recordings Yet", systemImage: "record.circle",
                                       description: Text("Schedule a recording, or record from the guide."))
                    .padding(.vertical, 40)
            }
        }
        .frame(minHeight: server.library.isEmpty ? 220 : 0)
        .task(id: server.library.map(\.id)) {
            // TheTVDB: artwork and episode names, one recording at a time.
            guard model.tvdb.isAvailable else { return }
            for item in server.library where model.tvdb.match(title: item.title, airDate: item.start) == nil {
                await model.tvdb.lookUp(title: item.title, airDate: item.start)
                if Task.isCancelled { return }
            }
        }
    }

    private var demoGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], spacing: 18) {
            ForEach(MockData.recordings) { recording in
                Button {
                    model.play(PlayableVideo(title: recording.title, subtitle: recording.subtitle, duration: 3600, position: 3600 * recording.progress))
                } label: {
                    RecordingCard(recording: recording)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { exporting = recording } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                    Button(role: .destructive) {} label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
    }

    private var scheduledColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: "Scheduled").padding(.bottom, 16)
            if live {
                liveScheduled
                SeriesListSection().padding(.top, 18)
            } else {
                demoScheduled
            }
            Button {
                if live {
                    showsSchedule = true
                } else {
                    scheduled.append(ScheduledRecording(title: "Midnight Frequency", channel: "Apex One", when: "Next Tue · 8:00", isSeries: true))
                }
            } label: {
                Label("Schedule Recording", systemImage: "plus")
                    .font(.zed(14, .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.glass)
            .disabled(live && server.channels.isEmpty)
            .padding(.top, 16)
        }
        .padding(20)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private var liveScheduled: some View {
        let failed = server.recordings.filter { $0.status == .failed }.sorted { $0.start > $1.start }.prefix(3)
        if server.upcoming.isEmpty && failed.isEmpty {
            Text("Nothing scheduled.").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 8)
        }
        ForEach(server.upcoming) { item in
            scheduledRow(title: item.title, detail: "\(item.channelName ?? "Recording") · \(DVRFormat.when(item.start))",
                         isSeries: item.seriesId != nil, warning: server.conflicts.contains { $0.recordings.contains(item.id) } ? "CONFLICT" : nil)
                .contextMenu {
                    Button(role: .destructive) { perform { try await server.cancel(item.id) } } label: { Label("Cancel Recording", systemImage: "xmark.circle") }
                    if let id = item.seriesId {
                        if let series = server.series(id) {
                            Button { editingSeries = series } label: { Label("Edit Series…", systemImage: "slider.horizontal.3") }
                        }
                        Button(role: .destructive) { perform { try await server.cancelSeries(id) } } label: { Label("Cancel Series", systemImage: "repeat.circle") }
                    }
                }
        }
        ForEach(Array(failed)) { item in
            scheduledRow(title: item.title, detail: item.error ?? "Failed", isSeries: false, warning: "FAILED")
                .contextMenu {
                    Button(role: .destructive) { perform { try await server.delete(item.id) } } label: { Label("Remove", systemImage: "trash") }
                }
        }
    }

    private func scheduledRow(title: String, detail: String, isSeries: Bool, warning: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Palette.live.opacity(0.16))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.live.opacity(0.4), lineWidth: 1))
                .frame(width: 34, height: 34)
                .overlay(Circle().fill(Palette.live).frame(width: 11, height: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.zed(14, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text(detail).font(.zCaption).lineLimit(2).foregroundStyle(Palette.textSecondary)
                HStack(spacing: 6) {
                    if isSeries { OutlineTag(text: "SERIES") }
                    if let warning { OutlineTag(text: warning, tint: Palette.live) }
                }
                .padding(.top, isSeries || warning != nil ? 5 : 0)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var demoScheduled: some View {
            ForEach(scheduled) { item in
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Palette.live.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.live.opacity(0.4), lineWidth: 1))
                        .frame(width: 34, height: 34)
                        .overlay(Circle().fill(Palette.live).frame(width: 11, height: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.zed(14, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                        Text("\(item.channel) · \(item.when)").font(.zCaption).foregroundStyle(Palette.textSecondary)
                        if item.isSeries { OutlineTag(text: "SERIES").padding(.top, 5) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 14)
                .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
    }
}

/// This device's own storage, in the decimal gigabytes Apple sells it by.
struct DeviceStorage {
    var used: Double
    var total: Double

    static var current: DeviceStorage? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity, total > 0,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return DeviceStorage(used: max(Double(total) - Double(free), 0) / 1e9, total: Double(total) / 1e9)
    }
}

struct StorageMeter: View {
    var used: Double
    var total: Double

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(Int(used)) GB of \(Int(total)) GB").foregroundStyle(Palette.textSecondary)
                Spacer()
                Text("\(Int((1 - used / total) * 100))% free").foregroundStyle(Palette.textTertiary)
            }
            .font(.zCaption)
            ProgressTrack(value: used / total, height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RecordingCard: View {
    var recording: Recording
    /// Recording right now: the REC tag turns red and pulses.
    var isRecording = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: recording.artwork, hue: recording.hue)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(isRecording ? .white : Palette.live).frame(width: 6, height: 6)
                            .phaseAnimator([1.0, 0.25]) { dot, phase in dot.opacity(isRecording ? phase : 1) } animation: { _ in .easeInOut(duration: 0.8) }
                        Text("REC").font(.zed(10, .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(isRecording ? AnyShapeStyle(Palette.live) : AnyShapeStyle(.black.opacity(0.45)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(9)
                }
                .overlay(alignment: .topTrailing) {
                    if !recording.badge.isEmpty {
                        Text(recording.badge).font(.mono(9, .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                            .padding(9)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(recording.duration).font(.zed(11)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).padding(10)
                }
                .overlay(alignment: .bottom) {
                    if recording.progress > 0 { ThumbnailProgress(value: recording.progress) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(recording.title).font(.zed(14.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 9)
            HStack {
                Text(recording.subtitle).lineLimit(1).foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 8)
                Text(recording.date).foregroundStyle(Palette.textTertiary)
            }
            .font(.zCaption)
            .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { DVRView() }.environment(AppModel())
}
