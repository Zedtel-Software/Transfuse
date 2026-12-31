import SwiftUI
import UniformTypeIdentifiers

/// Settings › Sources & Integrations (design 4a): Jellyfin, Transfuse/UHF server, M3U import,
/// local files, Trakt, TheTVDB, OpenSubtitles, their API keys, and VPN exits.
struct SourcesView: View {
    /// Pushed from the Settings hub (no own navigation stack or Done button).
    var embedded = false

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var groups = SourcesView.rows
    @State private var importing: Integration?
    @State private var importMessage: String?
    @State private var playlistRow: Integration?
    @State private var asksForAddress = false
    @State private var address = ""
    @State private var showsServer = false
    @State private var showsIPTV = false
    @State private var showsPinePods = false
    @State private var showsJellyfin = false
    @State private var showsCalibre = false
    @State private var showsTrakt = false
    @State private var showsTVDB = false
    @State private var showsOpenSubtitles = false
    @State private var showsKeys = false

    /// The sources the app supports. `display` fills in each one's real state.
    private static let rows: [IntegrationGroup] = [
        IntegrationGroup(label: "Media Sources", rows: [
            Integration(name: "Jellyfin", detail: "", letter: "J", hue: 268, action: .connect, actionTitle: "Connect"),
            Integration(name: "Diffuse", detail: "", letter: "T", hue: 165, action: .connect, actionTitle: "Connect"),
            Integration(name: "Calibre", detail: "", letter: "C", hue: 30, action: .connect, actionTitle: "Connect"),
            Integration(name: "IPTV (M3U + XMLTV)", detail: "Live TV from a playlist and guide", letter: "TV", hue: 190, action: .connect, actionTitle: "Set Up"),
            Integration(name: "PinePods", detail: "Podcast subscriptions and positions", letter: "PP", hue: 280, action: .connect, actionTitle: "Set Up"),
            Integration(name: "Import M3U Playlist", detail: "Send a playlist to your Diffuse server", letter: "M", hue: 30, action: .chooseFile, actionTitle: "Import"),
        ]),
        IntegrationGroup(label: "Metadata & Scrobbling", rows: [
            Integration(name: "Trakt", detail: "Scrobble what you watch · watch history", letter: "Tk", hue: 12, action: .connect, actionTitle: "Connect"),
            Integration(name: "TheTVDB", detail: "Series artwork & episode data for recordings", letter: "DB", hue: 150, action: .connect, actionTitle: "Set Up"),
            Integration(name: "OpenSubtitles", detail: "Find subtitles for anything you play", letter: "OS", hue: 95, action: .connect, actionTitle: "Set Up"),
            Integration(name: "API Keys", detail: "Keys for Trakt, TheTVDB and OpenSubtitles", letter: "K", hue: 220, action: .connect, actionTitle: "Edit"),
        ]),
        IntegrationGroup(label: "Network & Privacy", rows: [
            Integration(name: "VPN Exits", detail: "Route individual streams through a VPN location", letter: "V", hue: 205, action: .connect, actionTitle: "Set Up"),
        ]),
    ]

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack {
                content.toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    private var diffuseSharing: some View {
        VStack(alignment: .leading, spacing: 9) {
            Eyebrow(text: "Use Diffuse for")
            Picker("Use Diffuse for", selection: Binding(get: { model.chosenMode.flatMap(DiffuseMode.init) ?? model.diffuseMode },
                                                         set: { model.chosenMode = $0.rawValue })) {
                ForEach(DiffuseMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(note).font(.zCaption).foregroundStyle(Palette.textTertiary)
        }
    }

    /// With everything from Diffuse, your own addresses are set under Fallback URLs.
    private func fromDiffuseOnly(_ row: String) -> Bool {
        model.diffuseMode == .provider && [Self.jellyfinRow, Self.calibreRow, Self.iptvRow, "PinePods"].contains(row)
    }

    private var note: String {
        if let chosen = model.chosenMode, chosen != model.diffuseMode.rawValue { return "Close and reopen Transfuse to switch." }
        if model.diffuseMode == .off { return "Media comes from your own addresses." }
        if model.diffuseMode == .dvr { return "Media comes from your own addresses. Diffuse only records." }
        return model.fromDiffuse ? "Media comes from Diffuse. Add sources on its web page. For when it's down, see Settings, Fallback URLs."
            : "Diffuse is down, so your fallback addresses are in use."
    }

    private var content: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Connect libraries, live-TV servers, metadata providers and your VPN.")
                            .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                        HStack(spacing: 5) {
                            Text("Live TV and Web Radio from").font(.zed(12)).foregroundStyle(Palette.textTertiary)
                            ZedtelLogo(fontSize: 12)
                        }
                    }
                    .padding(.bottom, 6)

                    if model.server.baseURL != nil { diffuseSharing }

                    ForEach(groups.indices, id: \.self) { g in
                        VStack(alignment: .leading, spacing: 9) {
                            Eyebrow(text: groups[g].label)
                            GroupCard {
                                let shown = groups[g].rows.indices.filter { !fromDiffuseOnly(groups[g].rows[$0].name) }
                                ForEach(shown, id: \.self) { r in
                                    IntegrationRow(row: display(groups[g].rows[r])) { tap(group: g, row: r) }
                                        .overlay(alignment: .top) {
                                            if r != shown.first { Rectangle().fill(Palette.hairline).frame(height: 1) }
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Sources & Integrations")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showsServer) { ServerConnectView() }
            .sheet(isPresented: $showsIPTV) { IPTVSettingsView() }
            .sheet(isPresented: $showsPinePods) { PinePodsSettingsView() }
            .sheet(isPresented: $showsJellyfin) { JellyfinConnectView() }
            .sheet(isPresented: $showsCalibre) { CalibreConnectView() }
            .sheet(isPresented: $showsTrakt) { TraktConnectView() }
            .sheet(isPresented: $showsTVDB) { TVDBSettingsView() }
            .sheet(isPresented: $showsOpenSubtitles) { OpenSubtitlesSettingsView() }
            .sheet(isPresented: $showsKeys) { NavigationStack { APIKeysView() } }
            .fileImporter(
                isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                allowedContentTypes: allowedTypes
            ) { result in
                if case .success(let url) = result, let id = importing?.id {
                    importPlaylist(url, row: id)
                }
                importing = nil
            }
            .confirmationDialog("Import M3U Playlist",
                                isPresented: Binding(get: { playlistRow != nil && !asksForAddress }, set: { if !$0 && !asksForAddress { playlistRow = nil } }),
                                titleVisibility: .visible) {
                Button("Choose a File") {
                    importing = playlistRow
                    playlistRow = nil
                }
                Button("Enter a URL") { asksForAddress = true }
            }
            .alert("Playlist URL", isPresented: $asksForAddress) {
                TextField("http://…", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Import") {
                    if let row = playlistRow?.id { importPlaylist(address: address, row: row) }
                    playlistRow = nil
                }
                Button("Cancel", role: .cancel) { playlistRow = nil }
            }
            .alert("M3U Playlist", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
    }

    private func importPlaylist(address: String, row: Integration.ID) {
        guard model.server.isConnected, let api = model.server.api else {
            importMessage = "Connect your Diffuse server first. It keeps the channels."
            return
        }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let count = try await api.importChannels(from: address)
                await model.server.refresh()
                markConnected(row, detail: "From a URL · \(count) channels")
                importMessage = "Imported \(count) channels."
            } catch {
                importMessage = "Couldn't import that address. \(error.localizedDescription)"
            }
        }
    }

    /// Sends the chosen playlist to the Diffuse server, which is where channels live.
    private func importPlaylist(_ url: URL, row: Integration.ID) {
        guard model.server.isConnected, let api = model.server.api else {
            importMessage = "Connect your Diffuse server first. It keeps the channels."
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let playlist = try? Data(contentsOf: url) else {
            importMessage = "Couldn't read \(url.lastPathComponent)."
            return
        }
        let name = url.lastPathComponent
        importMessage = nil
        Task {
            do {
                let count = try await api.importChannels(playlist: playlist)
                await model.server.refresh()
                markConnected(row, detail: "\(name) · \(count) channels")
                importMessage = "Imported \(count) channels from \(name)."
            } catch {
                importMessage = "Couldn't import \(name). \(error.localizedDescription)"
            }
        }
    }

    private var allowedTypes: [UTType] {
        let names = ["m3u", "m3u8"]
        return names.compactMap { UTType(filenameExtension: $0) } + [.plainText]
    }

    private static let serverRow = "Diffuse"
    private static let iptvRow = "IPTV (M3U + XMLTV)"
    private static let playlistRowName = "Import M3U Playlist"

    private static let jellyfinRow = "Jellyfin"
    private static let calibreRow = "Calibre"
    private static let vpnRow = "VPN Exits"
    private static let traktRow = "Trakt"
    private static let tvdbRow = "TheTVDB"
    private static let openSubtitlesRow = "OpenSubtitles"
    private static let keysRow = "API Keys"

    private func displayTrakt(_ row: Integration) -> Integration {
        var row = row
        switch model.trakt.state {
        case .needsKeys:
            row.actionTitle = "Add Key"
            row.detail = "Needs the app's Trakt client ID and secret"
        case .signedIn:
            row.action = .connected
            row.actionTitle = "Connected"
            row.detail = model.trakt.username.map { "Scrobbling as \($0)" } ?? "Scrobbling what you watch"
        case .signingIn(let code):
            row.actionTitle = "Waiting…"
            row.detail = "Enter \(code.userCode) at trakt.tv/activate"
        case .failed(let reason):
            row.actionTitle = "Retry"
            row.detail = reason
        case .signedOut:
            break
        }
        return row
    }

    /// Rows that only need their API key.
    private func keyed(_ row: Integration, available: Bool, on: String) -> Integration {
        var row = row
        if available {
            row.action = .connected
            row.actionTitle = "On"
            row.detail = on
        } else {
            row.actionTitle = "Add Key"
        }
        return row
    }

    /// The Diffuse server and Jellyfin rows show the real connections.
    private func display(_ row: Integration) -> Integration {
        if row.name == Self.jellyfinRow { return displayJellyfin(row) }
        if row.name == "PinePods", model.pinepods.isConfigured {
            var row = row
            row.action = .connected
            row.actionTitle = "Edit"
            return row
        }
        if row.name == Self.iptvRow, model.iptv.isConfigured {
            var row = row
            row.action = .connected
            row.actionTitle = "Edit"
            row.detail = model.iptv.summary
            return row
        }
        if row.name == Self.calibreRow { return displayCalibre(row) }
        if row.name == Self.vpnRow { return displayVPN(row) }
        if row.name == Self.traktRow { return displayTrakt(row) }
        if row.name == Self.tvdbRow { return keyed(row, available: APIKeys.hasTVDB, on: "\(model.tvdb.matches.count) recordings matched") }
        if row.name == Self.openSubtitlesRow {
            let who = model.openSubtitles.username.map { "Signed in as \($0)" } ?? "5 downloads a day without an account"
            return keyed(row, available: APIKeys.hasOpenSubtitles, on: who)
        }
        guard row.name == Self.serverRow else { return row }
        var row = row
        let server = model.server
        switch server.state {
        case .connected:
            row.action = .connected
            row.actionTitle = "Connected"
            row.detail = "\(server.name) · \(server.channels.count) channels · \(server.library.count) recordings"
        case .connecting:
            row.action = .connect
            row.actionTitle = "Connecting…"
            row.detail = server.baseURL?.host() ?? "Connecting…"
        case .needsPassword:
            row.action = .connect
            row.actionTitle = "Sign In"
            row.detail = "\(server.name) needs its password"
        case .offline(let reason):
            row.action = .connect
            row.actionTitle = "Retry"
            row.detail = "Offline · \(reason)"
        case .notConfigured:
            row.action = .connect
            row.actionTitle = "Connect"
            row.detail = "Your DVR · live TV recordings"
        }
        return row
    }

    private func displayCalibre(_ row: Integration) -> Integration {
        var row = row
        let calibre = model.calibre
        switch calibre.state {
        case .connected:
            row.action = .connected
            row.actionTitle = "Connected"
            row.detail = "\(calibre.name) · \(model.shelf.books.count) on this device"
        case .connecting:
            row.action = .connect
            row.actionTitle = "Connecting…"
            row.detail = calibre.baseURL?.host() ?? "Connecting…"
        case .signedOut:
            row.action = .connect
            row.actionTitle = "Sign In"
            row.detail = "\(calibre.name) needs your password"
        case .offline(let reason):
            row.action = .connect
            row.actionTitle = "Retry"
            row.detail = "Offline · \(reason)"
        case .notConfigured:
            row.action = .connect
            row.actionTitle = "Connect"
            row.detail = "Your ebook library (content server or OPDS)"
        }
        return row
    }

    /// VPN routing lives on the Diffuse server (per channel, station or podcast).
    private func displayVPN(_ row: Integration) -> Integration {
        var row = row
        let server = model.server
        if server.status?.vpnExits == true {
            row.action = server.exits.isEmpty ? .connect : .connected
            row.actionTitle = server.exits.isEmpty ? "Add" : "Manage"
            row.detail = server.exits.isEmpty ? "No exits yet · add WireGuard or a proxy"
                : server.exits.map { "\($0.flag) \($0.name)" }.joined(separator: " · ")
        } else {
            row.action = .connect
            row.actionTitle = "Set Up"
            row.detail = server.isConnected ? "Update your Diffuse server for VPN exits" : "Needs a Diffuse server"
        }
        return row
    }

    private func displayJellyfin(_ row: Integration) -> Integration {
        var row = row
        let jellyfin = model.jellyfin
        switch jellyfin.state {
        case .connected:
            row.action = .connected
            row.actionTitle = "Connected"
            row.detail = "\(jellyfin.serverName ?? "Jellyfin") · \(jellyfin.movieCount) movies · \(jellyfin.showCount) shows"
        case .connecting:
            row.action = .connect
            row.actionTitle = "Connecting…"
            row.detail = jellyfin.baseURL?.host() ?? "Connecting…"
        case .signedOut:
            row.action = .connect
            row.actionTitle = "Sign In"
            row.detail = "\(jellyfin.userName ?? "Your session") ended · sign in again"
        case .offline(let reason):
            row.action = .connect
            row.actionTitle = "Retry"
            row.detail = "Offline · \(reason)"
        case .notConfigured:
            row.action = .connect
            row.actionTitle = "Connect"
            row.detail = "Movies, shows and music"
        }
        return row
    }

    private func tap(group g: Int, row r: Int) {
        let row = groups[g].rows[r]
        if row.name == Self.serverRow {
            showsServer = true
            return
        }
        if row.name == Self.iptvRow {
            showsIPTV = true
            return
        }
        if row.name == "PinePods" {
            showsPinePods = true
            return
        }
        if row.name == Self.jellyfinRow {
            showsJellyfin = true
            return
        }
        if row.name == Self.calibreRow {
            showsCalibre = true
            return
        }
        if row.name == Self.vpnRow {
            showsServer = true // VPN Exits are in the server's settings
            return
        }
        switch row.name {
        case Self.traktRow: showsTrakt = true; return
        case Self.tvdbRow: showsTVDB = true; return
        case Self.openSubtitlesRow: showsOpenSubtitles = true; return
        case Self.keysRow: showsKeys = true; return
        // Stays tappable once imported, to import again.
        case Self.playlistRowName: playlistRow = row; return
        default: break
        }
    }

    private func markConnected(_ id: Integration.ID, detail: String) {
        for g in groups.indices {
            if let r = groups[g].rows.firstIndex(where: { $0.id == id }) {
                groups[g].rows[r].action = .connected
                groups[g].rows[r].actionTitle = "Connected"
                groups[g].rows[r].detail = detail
            }
        }
    }
}

private struct IntegrationRow: View {
    var row: Integration
    var action: () -> Void
    /// Still tappable when connected (opens the row's settings).
    var managesConnection: Bool {
        ["IPTV (M3U + XMLTV)", "PinePods", "Diffuse", "Jellyfin", "Calibre", "VPN Exits", "Trakt", "TheTVDB", "OpenSubtitles", "API Keys"].contains(row.name)
    }

    /// Each service's own icon; a letter where there's none.
    @ViewBuilder private var icon: some View {
        let logos = ["Jellyfin": "ServiceJellyfin", "PinePods": "ServicePinepods", "Calibre": "ServiceCalibre",
                     "Trakt": "ServiceTrakt", "TheTVDB": "ServiceTvdb"]
        if row.name == "Diffuse" {
            DiffuseMark().frame(width: 40, height: 40)
        } else if let logo = logos[row.name] {
            Image(logo).resizable().scaledToFit().frame(width: 40, height: 40)
        } else {
            LetterTile(letter: row.letter, hue: row.hue)
        }
    }

    var body: some View {
        HStack(spacing: 15) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.zed(15.5, .semibold)).lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(Palette.textPrimary)
                Text(row.detail).font(.zed(12.5)).lineLimit(1).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 8)
            Button(action: action) {
                ViewThatFits(in: .horizontal) {
                    actionLabel(iconOnly: false)
                    actionLabel(iconOnly: true)
                }
            }
            .buttonStyle(.plain)
            .disabled(row.action == .connected && !managesConnection)
            .accessibilityLabel(row.actionTitle)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    @ViewBuilder private func actionLabel(iconOnly: Bool) -> some View {
        switch row.action {
        case .connected:
            Label(row.actionTitle, systemImage: "checkmark")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
                .font(.zed(13.5, .semibold))
                .foregroundStyle(Palette.success)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Palette.success.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.success.opacity(0.4), lineWidth: 1))
        case .chooseFile:
            Label(row.actionTitle, systemImage: "square.and.arrow.up")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
                .font(.zed(13.5, .semibold))
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        case .connect:
            Text(row.actionTitle)
                .font(.zed(13.5, .semibold))
                .foregroundStyle(Palette.primaryButtonText)
                .padding(.horizontal, 20)
                .frame(height: 38)
                .background(Palette.primaryButtonFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }
}

/// Shows only the icon when space is tight.
struct AdaptiveLabelStyle: LabelStyle {
    var iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            HStack(spacing: 6) { configuration.icon; configuration.title }
        }
    }
}
