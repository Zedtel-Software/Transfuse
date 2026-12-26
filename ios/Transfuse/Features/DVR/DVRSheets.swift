import SwiftUI

/// Recording Conflict + Manage Storage (design 6a). Live on a connected Transfuse Server.
struct ConflictSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var items = MockData.conflicts
    @State private var storage = MockData.storageItems
    /// Live: ids of conflicting recordings to keep.
    @State private var keep: Set<String> = []
    @State private var working = false
    @State private var failure: String?

    private var server: ServerConnection { model.server }
    private var live: Bool { server.isConnected }
    private var tuners: Int { live ? server.tuners : 2 }
    private var conflict: ServerConflict? { server.conflicts.first }
    private var conflicting: [ServerRecording] { conflict?.recordings.compactMap { server.recording($0) } ?? [] }
    private var keepCount: Int { live ? conflicting.filter { keep.contains($0.id) || $0.status != .scheduled }.count : items.filter(\.keep).count }

    private var subtitle: String {
        guard live else { return "All 2 tuners are in use at 8:00. Choose what to keep." }
        guard let conflict else { return "No conflicts. Every scheduled recording has a tuner." }
        return "\(DVRFormat.allTuners(tuners)) in use at \(conflict.start.formatted(date: .omitted, time: .shortened)). Choose what to keep."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SheetHeader(systemImage: live && conflict == nil ? "checkmark.circle" : "exclamationmark.triangle",
                                title: live && conflict == nil ? "No Conflicts" : "Recording Conflict",
                                subtitle: subtitle, tint: live && conflict == nil ? Palette.success : Palette.highlight)

                    VStack(spacing: 6) {
                        if live {
                            ForEach(conflicting) { recording in
                                conflictRow(title: recording.title,
                                            detail: "\(recording.channelName ?? "Recording") · \(recording.start.formatted(date: .omitted, time: .shortened))",
                                            keep: recording.status == .scheduled ? keep.contains(recording.id) : nil) {
                                    if keep.contains(recording.id) { keep.remove(recording.id) } else { keep.insert(recording.id) }
                                }
                            }
                        } else {
                            ForEach($items) { $item in
                                conflictRow(title: item.title, detail: "\(item.channel) · \(item.time)", keep: item.keep) { item.keep.toggle() }
                            }
                        }
                    }

                    if !live || conflict != nil {
                        HStack(spacing: 12) {
                            WideButton(title: working ? "Resolving…" : "Resolve — Keep \(keepCount) selected") { resolve() }
                                .disabled(keepCount > tuners || working)
                            WideButton(title: "Cancel", prominent: false) { dismiss() }
                                .frame(maxWidth: 120)
                        }
                        if keepCount > tuners {
                            Text("Only \(tuners) tuner\(tuners == 1 ? " is" : "s are") available — drop \(keepCount - tuners == 1 ? "one recording" : "\(keepCount - tuners) recordings").")
                                .font(.zCaption).foregroundStyle(Palette.live)
                        }
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                    }

                    manageStorage
                }
                .padding(20)
            }
            .background(Palette.background.ignoresSafeArea())
            .toolbar { CloseToolbar { dismiss() } }
        }
        .onAppear { keepDefaults() }
        .onChange(of: conflict) { keepDefaults() }
    }

    /// Keep the earliest-scheduled recordings that fit the tuners.
    private func keepDefaults() {
        guard live else { return }
        let busy = conflicting.filter { $0.status != .scheduled }.count
        keep = Set(conflicting.filter { $0.status == .scheduled }.prefix(max(tuners - busy, 0)).map(\.id))
    }

    private func resolve() {
        guard live else { dismiss(); return }
        let drop = conflicting.filter { $0.status == .scheduled && !keep.contains($0.id) }
        working = true
        Task {
            defer { working = false }
            do {
                for recording in drop { try await server.cancel(recording.id) }
                if server.conflicts.isEmpty { dismiss() }
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    /// `keep == nil`: already recording, so it can't be dropped here.
    private func conflictRow(title: String, detail: String, keep: Bool?, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            ArtPlaceholder(cornerRadius: 11).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.zed(15.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                Text(detail).font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 8)
            if let keep {
                Button(action: toggle) {
                    Group {
                        if keep {
                            Label("Keep", systemImage: "checkmark").foregroundStyle(Palette.success)
                        } else {
                            Text("Don't record").foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .font(.zed(13, .bold))
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(keep ? Palette.success.opacity(0.16) : Palette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(keep ? Palette.success.opacity(0.45) : Palette.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
            } else {
                OutlineTag(text: "RECORDING", tint: Palette.live)
            }
        }
        .padding(13)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
    }

    // MARK: Manage Storage

    private struct StorageTile: Identifiable {
        var id: String
        var title: String
        var detail: String
        var size: String
        var delete: () -> Void
    }

    private var tiles: [StorageTile] {
        if live {
            return server.library.filter { $0.status != .recording }.sorted { $0.bytes > $1.bytes }.prefix(6).map { recording in
                StorageTile(id: recording.id, title: recording.title, detail: DVRFormat.recordedDate(recording.start),
                            size: ByteCountFormatter.string(fromByteCount: recording.bytes, countStyle: .file)) {
                    Task {
                        do { try await server.delete(recording.id) } catch { failure = error.localizedDescription }
                    }
                }
            }
        }
        return storage.map { item in
            StorageTile(id: item.id.uuidString, title: item.title, detail: item.count, size: item.size) {
                withAnimation { storage.removeAll { $0.id == item.id } }
            }
        }
    }

    private var freeText: String {
        guard live, let target = server.activeStorage else { return "18 GB left" }
        return ByteCountFormatter.string(fromByteCount: Int64(target.freeBytes), countStyle: .file) + " left"
    }

    private var usedFraction: Double {
        guard live, let target = server.activeStorage, target.totalBytes > 0 else { return 0.93 }
        return Double(target.totalBytes - target.freeBytes) / Double(target.totalBytes)
    }

    private var manageStorage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Manage Storage").font(.zed(15, .bold)).foregroundStyle(Palette.textPrimary)
                Spacer()
                Text("Free up space to record — \(Text(freeText).font(.zed(12.5, .semibold)).foregroundStyle(Palette.highlight))")
                    .font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    if live {
                        Rectangle().fill(Palette.accent).frame(width: geo.size.width * usedFraction)
                    } else {
                        Rectangle().fill(Palette.accent).frame(width: geo.size.width * 0.42)
                        Rectangle().fill(Color.tile(hue: 200, brightness: 0.75)).frame(width: geo.size.width * 0.31)
                        Rectangle().fill(Palette.highlight).frame(width: geo.size.width * 0.20)
                    }
                    Spacer(minLength: 0)
                }
                .background(Palette.textPrimary.opacity(0.14))
                .clipShape(Capsule())
            }
            .frame(height: 8)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                ForEach(tiles) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.zed(12.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                        Text(item.detail).font(.zed(11)).foregroundStyle(Palette.textSecondary)
                        HStack {
                            Text(item.size).font(.zed(12, .bold)).foregroundStyle(Palette.highlight)
                            Spacer()
                            Button(action: item.delete) {
                                Image(systemName: "trash").font(.system(size: 12))
                                    .foregroundStyle(Palette.live)
                                    .frame(width: 26, height: 26)
                                    .background(Palette.live.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete \(item.title)")
                        }
                        .padding(.top, 6)
                    }
                    .padding(12)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(18)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Settings › DVR › Recording Storage (design 6a).
struct DVRProvidersView: View {
    @Environment(AppModel.self) private var model
    @State private var active = MockData.dvrProviders[0].id
    @State private var addingNAS = false
    @State private var addingStorage = false
    @State private var checking: String?
    @State private var removing: ServerStorage?
    @State private var failure: String?

    private var server: ServerConnection { model.server }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose where recordings are saved. Combine a local DVR with cloud or network backends.")
                    .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                    .padding(.bottom, 8)
                Eyebrow(text: model.server.isConnected ? "On \(server.name)" : "Providers")
                if server.isConnected {
                    ForEach(server.storage) { target in
                        liveRow(target)
                            .contextMenu {
                                Button("Check Now", systemImage: "arrow.clockwise") { check(target) }
                                if target.removable == true {
                                    Button("Remove", systemImage: "trash", role: .destructive) { removing = target }
                                }
                            }
                    }
                    Button { addingStorage = true } label: {
                        Label("Add Storage", systemImage: "plus")
                            .font(.zed(15, .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18).padding(.vertical, 15)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.accent)
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                    }
                } else {
                    demoRows
                }
                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: "info.circle").foregroundStyle(Palette.accent)
                    Text(server.isConnected
                         ? "Network shares are written directly; cloud targets record locally, then upload. If a target is offline, Transfuse falls back to the Local DVR. Touch and hold a target to check or remove it."
                         : "Recordings can span multiple backends. Transfuse records to the active provider and falls back to Local DVR if a cloud target is offline.")
                        .font(.zed(13.5)).foregroundStyle(Palette.textSecondary)
                }
                .padding(.horizontal, 18).padding(.vertical, 15)
                .background(Palette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.accent.opacity(0.3), lineWidth: 1))
                .padding(.top, 8)
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Recording Storage")
        .sheet(isPresented: $addingNAS) {
            AddNASSheet { active = MockData.dvrProviders[2].id }
        }
        .sheet(isPresented: $addingStorage) { AddServerStorageSheet() }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
                            titleVisibility: .visible, presenting: removing) { target in
            Button("Remove", role: .destructive) {
                Task {
                    do { try await server.removeStorage(target.id); failure = nil } catch { failure = error.localizedDescription }
                }
            }
        } message: { target in
            Text(target.isCloud ? "Files already uploaded stay in the cloud." : "Files in the folder stay where they are.")
        }
        .task { if server.isConnected { await server.refresh() } }
    }

    private func check(_ target: ServerStorage) {
        checking = target.id
        Task {
            defer { checking = nil }
            do {
                let result = try await server.checkStorage(target.id)
                failure = result.online ? nil : "\(target.name): \(result.error ?? "offline")"
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func liveRow(_ target: ServerStorage) -> some View {
        let letter = target.kind == "rclone" ? "C" : target.kind == "path" ? "N" : "L"
        let hue: Double = target.kind == "rclone" ? 210 : target.kind == "path" ? 200 : 170
        let free = ByteCountFormatter.string(fromByteCount: Int64(target.freeBytes), countStyle: .file)
        let detail = checking == target.id ? "Checking…"
            : target.online
            ? (target.isCloud ? (target.totalBytes > 0 ? "\(free) free · uploads after recording" : "Cloud · uploads after recording")
               : "\(free) free · \(target.path)")
            : "Offline · \(target.error ?? target.path)"
        return HStack(spacing: 16) {
            LetterTile(letter: letter, hue: hue, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 9) {
                    Text(target.name).font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
                    if target.active { OutlineTag(text: "ACTIVE", tint: Palette.success) }
                    if !target.online { OutlineTag(text: "OFFLINE", tint: Palette.live) }
                }
                Text(detail).font(.zed(13)).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 8)
            if target.active {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Palette.success, in: Circle())
            } else {
                Button("Use") {
                    Task {
                        do { try await server.useStorage(target.id); failure = nil } catch { failure = error.localizedDescription }
                    }
                }
                .buttonStyle(.glass)
                .font(.zed(13, .semibold))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
    }

    @ViewBuilder private var demoRows: some View {
                ForEach(MockData.dvrProviders) { provider in
                    HStack(spacing: 16) {
                        LetterTile(letter: provider.letter, hue: provider.hue, size: 46)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 9) {
                                Text(provider.name).font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
                                if provider.id == active { OutlineTag(text: "ACTIVE", tint: Palette.success) }
                            }
                            Text(provider.detail).font(.zed(13)).lineLimit(1).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer(minLength: 8)
                        if provider.id == active {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Palette.success, in: Circle())
                        } else {
                            Button("Use") {
                                if provider.name.hasPrefix("Network") { addingNAS = true } else { active = provider.id }
                            }
                            .buttonStyle(.glass)
                            .font(.zed(13, .semibold))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 15)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                }
    }
}

/// Add Network Storage (design 7a).
struct AddNASSheet: View {
    var onConnect: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var server = "smb://nas.local"
    @State private var share = "/dvr"
    @State private var port = "445"
    @State private var user = "alex"
    @State private var password = "password"
    @State private var reveal = false
    @State private var tested = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(systemImage: "externaldrive.connected.to.line.below", title: "Add Network Storage",
                        subtitle: "SMB / NAS · records over your LAN", tint: Color.tile(hue: 200, brightness: 0.7))
                .padding(.bottom, 10)

            Eyebrow(text: "Server", size: 10.5).padding(.top, 10).padding(.bottom, 8)
            field { TextField("Server", text: $server).textInputAutocapitalization(.never).keyboardType(.URL) }
            HStack(spacing: 10) {
                labeledField("Share") { TextField("Share", text: $share) }
                labeledField("Port") { TextField("Port", text: $port).keyboardType(.numberPad) }.frame(width: 96)
            }
            .padding(.top, 10)

            Eyebrow(text: "Credentials", size: 10.5).padding(.top, 14).padding(.bottom, 8)
            field { TextField("Username", text: $user).textInputAutocapitalization(.never) }
            field {
                HStack {
                    if reveal { TextField("Password", text: $password) } else { SecureField("Password", text: $password) }
                    Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityLabel(reveal ? "Hide password" : "Show password")
                }
            }
            .padding(.top, 10)

            Button { tested = true } label: {
                Label(tested ? "Reachable · 4.0 TB free" : "Test Connection", systemImage: tested ? "checkmark.circle" : "network")
                    .font(.zed(13, .semibold))
                    .foregroundStyle(Palette.success)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(Palette.success.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.success.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 16)

            Spacer(minLength: 20)
            VStack(spacing: 10) {
                WideButton(title: "Connect & Use for DVR") { onConnect(); dismiss() }
                WideButton(title: "Cancel", prominent: false) { dismiss() }
            }
        }
        .padding(22)
        .onChange(of: server) { tested = false }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.zed(15))
            .padding(.horizontal, 15)
            .frame(height: 50)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
    }

    private func labeledField<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.zed(10)).foregroundStyle(Palette.textTertiary)
            content().font(.zed(14))
        }
        .padding(.horizontal, 15)
        .frame(height: 50)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
    }
}

/// Export Recording (design 17a). With a Transfuse Server the server converts the recording,
/// the app downloads it, then hands it to Files, Photos or the share sheet.
struct DVRExportSheet: View {
    var recording: Recording

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var target = "Files"
    @State private var format = "MP4 · Original"
    @State private var exporting = false
    @State private var progress = ""
    @State private var failure: String?
    @State private var done: String?
    @State private var file: URL?
    @State private var movingToFiles = false
    @State private var sharing = false

    private let targets: [(name: String, detail: String, systemImage: String, hue: Double)] = [
        ("Files", "On My iPhone", "folder", 220),
        ("Photos", "Library", "photo", 150),
        ("Plex / Jellyfin", "Media server", "server.rack", 170),
        ("AirDrop", "Nearby", "dot.radiowaves.left.and.right", 0),
    ]
    private static let formats = ["MP4 · Original": "mp4", "MKV": "mkv", "720p": "720p"]

    private var serverRecording: ServerRecording? { recording.serverID.flatMap { model.server.recording($0) } }
    private var live: Bool { serverRecording != nil }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 13) {
                    ArtPlaceholder(cornerRadius: 8, hue: recording.hue).frame(width: 74, height: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recording.title).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                        Text("\(recording.date) · \(recording.duration) · \(DVRFormat.size(gigabytes: recording.sizeGB))")
                            .font(.zCaption).foregroundStyle(Palette.textSecondary)
                    }
                    Spacer()
                }
                .padding(13)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Eyebrow(text: "Export to", size: 10.5).padding(.top, 22).padding(.bottom, 11)
                VStack(spacing: 9) {
                    ForEach(targets, id: \.name) { t in
                        let unavailable = live && t.name == "Plex / Jellyfin"
                        Button { target = t.name } label: {
                            OptionRow(title: t.name, selected: target == t.name) {
                                IconTile(systemImage: t.systemImage, tint: t.hue == 0 ? Palette.textPrimary : Color.tile(hue: t.hue, brightness: 0.75))
                            } trailing: {
                                Text(unavailable ? "Coming soon" : t.detail).font(.zed(13)).foregroundStyle(Palette.textTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(unavailable)
                        .opacity(unavailable ? 0.5 : 1)
                    }
                }

                Eyebrow(text: "Format", size: 10.5).padding(.top, 20).padding(.bottom, 11)
                HStack(spacing: 8) {
                    ForEach(["MP4 · Original", "MKV", "720p"], id: \.self) { f in
                        ChoiceChip(title: f, selected: format == f) { format = f }
                    }
                }
                if live && target == "Photos" && format == "MKV" {
                    Text("Photos can't hold MKV; this saves an MP4 instead.").font(.zCaption).foregroundStyle(Palette.textTertiary).padding(.top, 10)
                }

                Spacer(minLength: 20)
                if exporting {
                    ProgressView(live ? progress : "Exporting to \(target)…").font(.zed(14)).frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                }
                if let done {
                    Label(done, systemImage: "checkmark.circle").font(.zed(14, .semibold)).foregroundStyle(Palette.success)
                        .frame(maxWidth: .infinity).padding(.bottom, 12)
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.zed(13)).foregroundStyle(Palette.live)
                        .frame(maxWidth: .infinity).padding(.bottom, 12)
                }
                WideButton(title: "Export · \(DVRFormat.size(gigabytes: recording.sizeGB))", systemImage: "square.and.arrow.down") {
                    if let serverRecording { export(serverRecording) } else { exporting = true }
                }
                .disabled(exporting)
            }
            .padding(22)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Export Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
            .fileMover(isPresented: $movingToFiles, file: file) { result in
                switch result {
                case .success: done = "Saved to Files"
                case .failure(let error): failure = error.localizedDescription
                }
            }
            .sheet(isPresented: $sharing) {
                if let file { ActivityView(items: [file]).presentationDetents([.medium, .large]) }
            }
        }
    }

    private func export(_ recording: ServerRecording) {
        var formatID = Self.formats[format] ?? "mp4"
        if target == "Photos" && formatID == "mkv" { formatID = "mp4" }
        exporting = true
        failure = nil
        done = nil
        Task {
            defer { exporting = false }
            do {
                let url = try await model.server.exportFile(recording, format: formatID) { progress = $0 }
                file = url
                switch target {
                case "Photos":
                    try await PhotoLibrary.saveVideo(url)
                    done = "Saved to Photos"
                case "AirDrop":
                    sharing = true
                default:
                    movingToFiles = true
                }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
