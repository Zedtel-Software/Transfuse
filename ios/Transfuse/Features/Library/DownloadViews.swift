import SwiftUI

/// Starts, shows and removes one film's or episode's download.
struct DownloadButton: View {
    var item: JellyfinItem
    var size: CGFloat = 44

    @Environment(AppModel.self) private var model

    private var record: DownloadRecord? {
        model.downloads.record(for: item.id, profile: model.activeProfile.key, isKid: model.isKidsMode)
    }

    var body: some View {
        if let record, record.state != .failed {
            Menu {
                Button(role: .destructive) { model.downloads.remove(record) } label: {
                    Label(record.state == .done ? "Remove Download" : "Cancel Download", systemImage: "trash")
                }
            } label: {
                icon(record)
            }
            .accessibilityLabel(record.state == .done ? "Downloaded" : "Downloading")
        } else {
            Button { model.downloads.add(item, profile: model.activeProfile.key) } label: { icon(record) }
                .buttonStyle(.plain)
                .accessibilityLabel(record == nil ? "Download" : "Download again")
        }
    }

    private func icon(_ record: DownloadRecord?) -> some View {
        ZStack {
            switch record?.state {
            case nil: Image(systemName: "arrow.down")
            case .queued: Image(systemName: "clock")
            case .downloading:
                Circle().trim(from: 0, to: max(record?.progress ?? 0, 0.03))
                    .stroke(Palette.highlight, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(9)
                Image(systemName: "stop.fill").font(.zed(10, .bold))
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success)
            case .failed: Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(Palette.live)
            }
        }
        .font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
        .frame(width: size, height: size)
        .glassEffect(.regular.interactive(), in: Circle())
    }
}

/// Everything kept on this device. Works with no server in reach.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model

    private var records: [DownloadRecord] {
        model.downloads.visible(to: model.activeProfile.key, isKid: model.isKidsMode)
    }

    var body: some View {
        List {
            ForEach(records) { record in
                Button { model.playDownload(record) } label: { row(record) }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) { model.downloads.remove(record) } label: { Label("Remove", systemImage: "trash") }
                    }
                    .contextMenu {
                        if record.state == .done {
                            Button { model.playDownload(record, fromStart: true) } label: { Label("Play from Beginning", systemImage: "backward.end") }
                        }
                        Button(role: .destructive) { model.downloads.remove(record) } label: { Label("Remove Download", systemImage: "trash") }
                    }
                    .listRowBackground(Palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.background.ignoresSafeArea())
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle",
                                       description: Text("Download a film or an episode to watch it offline."))
            }
        }
        .navigationTitle("Downloads")
        .task { await model.downloads.sync() }
    }

    private func row(_ record: DownloadRecord) -> some View {
        HStack(spacing: 14) {
            Group {
                if let name = record.artwork, let image = UIImage(contentsOfFile: model.downloads.file(name).path) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Palette.surface.overlay(Image(systemName: "film").foregroundStyle(Palette.textTertiary))
                }
            }
            .frame(width: 56, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(record.title).font(.zed(14.5, .semibold)).lineLimit(2).foregroundStyle(Palette.textPrimary)
                Text(record.subtitle).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                status(record)
            }
            Spacer(minLength: 8)
            if record.state == .done {
                Image(systemName: "play.fill").foregroundStyle(Palette.highlight)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func status(_ record: DownloadRecord) -> some View {
        switch record.state {
        case .queued: Text("Waiting").font(.zCaption).foregroundStyle(Palette.textTertiary)
        case .downloading: ProgressView(value: min(max(record.progress, 0), 1)).tint(Palette.highlight).frame(maxWidth: 220)
        case .failed:
            Text(record.failure ?? "Failed").font(.zCaption).lineLimit(2).foregroundStyle(Palette.live)
        case .done:
            Text(model.downloads.size(record).formatted(.byteCount(style: .file))).font(.zCaption).foregroundStyle(Palette.textTertiary)
        }
    }
}
