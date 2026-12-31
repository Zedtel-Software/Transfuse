import SwiftUI

/// Settings › Sources › Jellyfin: sign in to a Jellyfin server.
struct JellyfinConnectView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var reveal = false
    @State private var working = false
    @State private var error: String?
    /// Quick Connect: the code to approve elsewhere while we wait.
    @State private var quickCode: String?
    @State private var quickTask: Task<Void, Never>?
    /// Signed in: a code from another device (a TV) to approve.
    @State private var approveCode = ""
    @State private var approved: String?

    private var jellyfin: JellyfinConnection { model.jellyfin }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SheetHeader(systemImage: "play.square.stack", title: "Jellyfin",
                                subtitle: jellyfin.isConnected ? "Signed in as \(jellyfin.userName ?? "") · \(jellyfin.serverName ?? "")"
                                                               : "Movies, shows and music from your Jellyfin server",
                                tint: Color.tile(hue: 265, brightness: 0.72))
                        .padding(.bottom, 10)
                    if jellyfin.isConnected { connected } else { form }
                }
                .padding(22)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Jellyfin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
        }
        .onAppear {
            if address.isEmpty { address = jellyfin.baseURL?.absoluteString ?? "" }
            if username.isEmpty { username = jellyfin.userName ?? "" }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: "Server", size: 10.5).padding(.top, 10).padding(.bottom, 8)
            field {
                TextField("media.local or https://jellyfin.example.com", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)
            }
            Eyebrow(text: "Account", size: 10.5).padding(.top, 14).padding(.bottom, 8)
            field {
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
            }
            field {
                HStack {
                    Group {
                        if reveal { TextField("Password", text: $password) } else { SecureField("Password", text: $password) }
                    }
                    .textContentType(.password)
                    .submitLabel(.go)
                    .onSubmit(connect)
                    Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityLabel(reveal ? "Hide password" : "Show password")
                }
            }
            .padding(.top, 10)
            if jellyfin.state == .signedOut && error == nil {
                Text("Your Jellyfin session ended. Sign in again.").font(.zCaption).foregroundStyle(Palette.highlight).padding(.top, 10)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.zed(13)).foregroundStyle(Palette.live)
                    .padding(.top, 12)
            }
            WideButton(title: working ? "Signing In…" : "Sign In", systemImage: working ? nil : "person.crop.circle", action: connect)
                .disabled(working || quickCode != nil || address.trimmingCharacters(in: .whitespaces).isEmpty || username.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 22)

            if let quickCode {
                VStack(spacing: 10) {
                    Text("Enter this code in another Jellyfin app (Settings › Quick Connect) or the web dashboard:")
                        .font(.zed(13)).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
                    Text(quickCode).font(.mono(34, .bold)).tracking(6).foregroundStyle(Palette.textPrimary)
                        .textSelection(.enabled)
                        .accessibilityLabel("Code \(quickCode.map { String($0) }.joined(separator: " "))")
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for approval…").font(.zCaption).foregroundStyle(Palette.textTertiary)
                    }
                    Button("Cancel", role: .cancel) { cancelQuickConnect() }.font(.zed(14, .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 16)
            } else {
                WideButton(title: "Use Quick Connect", systemImage: "qrcode", prominent: false, action: startQuickConnect)
                    .disabled(working || address.trimmingCharacters(in: .whitespaces).isEmpty)
                    .padding(.top, 10)
                Text("Sign in without typing your password: approve a code from a device that's already signed in.")
                    .font(.zCaption).foregroundStyle(Palette.textTertiary).padding(.top, 8)
            }
        }
        .onDisappear { cancelQuickConnect() }
    }

    private func startQuickConnect() {
        error = nil
        quickTask = Task {
            do {
                quickCode = try await jellyfin.beginQuickConnect(at: address)
                try await jellyfin.finishQuickConnect()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            quickCode = nil
        }
    }

    private func cancelQuickConnect() {
        quickTask?.cancel()
        quickTask = nil
        quickCode = nil
    }

    private func connect() {
        guard !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await jellyfin.connect(to: address, username: username, password: password)
                password = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupCard {
                infoRow("Server", jellyfin.serverName ?? "")
                infoRow("Address", jellyfin.baseURL?.absoluteString ?? "")
                infoRow("Version", jellyfin.version ?? "–")
                infoRow("User", jellyfin.userName ?? "")
                infoRow("Libraries", jellyfin.libraries.map(\.name).formatted())
                infoRow("Movies", "\(jellyfin.movieCount)")
                infoRow("Shows", "\(jellyfin.showCount)")
            }
            Eyebrow(text: "Streaming Quality", size: 10.5).padding(.top, 8)
            GroupCard {
                qualityRow("Wi-Fi", systemImage: "wifi", selection: Binding(get: { jellyfin.wifiQuality }, set: { jellyfin.wifiQuality = $0 }))
                qualityRow("Cellular & Low Data Mode", systemImage: "antenna.radiowaves.left.and.right",
                           selection: Binding(get: { jellyfin.cellularQuality }, set: { jellyfin.cellularQuality = $0 }))
            }
            Text("Above the limit, Jellyfin converts the video down instead of sending the file as is. Now using \(jellyfin.onExpensiveNetwork ? "the cellular" : "the Wi-Fi") limit.")
                .font(.zCaption).foregroundStyle(Palette.textTertiary)
            Eyebrow(text: "Approve a Device", size: 10.5).padding(.top, 8)
            HStack(spacing: 10) {
                field {
                    TextField("Quick Connect code", text: $approveCode)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                }
                Button("Approve") {
                    let code = approveCode
                    Task {
                        do {
                            try await jellyfin.approveQuickConnect(code: code)
                            approved = "Approved \(code). That device is now signed in as \(jellyfin.userName ?? "you")."
                            approveCode = ""
                        } catch {
                            approved = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(approveCode.count < 6)
            }
            if let approved {
                Text(approved).font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
            HStack(spacing: 12) {
                WideButton(title: "Refresh", systemImage: "arrow.clockwise", prominent: false) {
                    Task { await jellyfin.refresh() }
                }
                WideButton(title: "Sign Out", systemImage: "rectangle.portrait.and.arrow.right", prominent: false, tint: Palette.live) {
                    Task { await jellyfin.disconnect() }
                }
            }
            .padding(.top, 8)
        }
        .padding(.top, 10)
    }

    private func qualityRow(_ label: String, systemImage: String, selection: Binding<JellyfinQuality>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).foregroundStyle(Palette.textSecondary).frame(width: 22)
            Text(label).foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 8)
            Picker(label, selection: selection) {
                ForEach(JellyfinQuality.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .font(.zed(14))
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1).opacity(label == "Wi-Fi" ? 0 : 1) }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Palette.textPrimary).lineLimit(1).truncationMode(.middle)
        }
        .font(.zed(14))
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1).opacity(label == "Server" ? 0 : 1) }
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.zed(15))
            .padding(.horizontal, 15)
            .frame(height: 50)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
    }
}

/// A Jellyfin series: backdrop, overview, seasons and episodes (resume / play from start).
struct JellyfinSeriesView: View {
    var series: JellyfinItem

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var episodes: [JellyfinItem] = []
    @State private var season: Int?
    @State private var failure: String?

    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var seasons: [Int] { Array(Set(episodes.compactMap(\.parentIndexNumber))).sorted() }
    private var shown: [JellyfinItem] { season.map { s in episodes.filter { $0.parentIndexNumber == s } } ?? episodes }
    private var next: JellyfinItem? { JellyfinConnection.episodeToPlay(episodes) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeroBackdrop(height: sizeClass == .regular ? 380 : 440, image: jellyfin.backdropURL(series)) { header }
                VStack(alignment: .leading, spacing: 16) {
                    if let overview = series.overview, !overview.isEmpty {
                        Text(overview).font(.zed(15)).lineSpacing(5).foregroundStyle(Palette.textSecondary)
                    }
                    HStack {
                        SectionHeader(title: "Episodes")
                        Spacer()
                        if seasons.count > 1 {
                            Picker("Season", selection: $season) {
                                ForEach(seasons, id: \.self) { Text("Season \($0)").tag(Optional($0)) }
                            }
                            .pickerStyle(.menu)
                        }
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                    }
                    LazyVStack(spacing: 10) {
                        ForEach(shown) { episode in
                            HStack(spacing: 8) {
                                Button { model.playJellyfin(episode) } label: { episodeRow(episode) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button { model.playJellyfin(episode, fromStart: true) } label: { Label("Play from Beginning", systemImage: "backward.end") }
                                    }
                                DownloadButton(item: episode, size: 38)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        // Again once the player has closed and Jellyfin knows where you got to.
        .task(id: "\(series.id)|\(jellyfin.stopsReported)") {
            do {
                episodes = try await jellyfin.episodes(of: series)
                if season == nil { season = next?.parentIndexNumber ?? seasons.first }
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: "Series", color: Palette.highlight).padding(.bottom, 12)
            Text(series.name).font(.zHero).tracking(-1.2).foregroundStyle(Palette.textPrimary).padding(.bottom, 12)
            HStack(spacing: 9) {
                if let year = series.productionYear { Text(String(year)).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary) }
                if let count = series.childCount { Text("\(count) season\(count == 1 ? "" : "s")").font(.zed(13)).foregroundStyle(Palette.textTertiary) }
                if let rating = series.officialRating { FormatChip(text: rating) }
            }
            .padding(.bottom, 16)
            if let next {
                PrimaryButton(title: next.resumePosition > 0 ? "Resume \(next.episodeLabel ?? "")" : "Play \(next.episodeLabel ?? "")") {
                    model.playJellyfin(next)
                }
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
    }

    private func episodeRow(_ episode: JellyfinItem) -> some View {
        HStack(spacing: 14) {
            RemoteArtwork(url: jellyfin.posterURL(episode), cornerRadius: 9)
                .frame(width: 128, height: 72)
                .overlay(alignment: .bottom) {
                    if episode.progress > 0 && !episode.isPlayed { ThumbnailProgress(value: episode.progress) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text([episode.episodeLabel, episode.name].compactMap { $0 }.joined(separator: " · "))
                    .font(.zed(14.5, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary)
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview).font(.zCaption).lineLimit(2).foregroundStyle(Palette.textSecondary)
                }
                Text(JellyfinConnection.duration(episode.runtime)).font(.zCaption).foregroundStyle(Palette.textTertiary)
            }
            Spacer(minLength: 8)
            if episode.isPlayed {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success).accessibilityLabel("Watched")
            }
        }
        .padding(10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A Jellyfin album: cover, Play / Shuffle, and the track list (tap to play from there).
struct JellyfinAlbumView: View {
    var album: JellyfinItem

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tracks: [JellyfinItem] = []
    @State private var failure: String?
    @State private var addingToPlaylist = false

    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var totalTime: TimeInterval { tracks.reduce(0) { $0 + $1.runtime } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                }
                VStack(spacing: 0) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        JellyfinTrackRow(track: track, number: track.indexNumber ?? index + 1,
                                         showsArtist: track.artists?.first.map { $0 != album.albumArtist } ?? false,
                                         isFirst: index == 0) {
                            model.playJellyfinTracks(tracks, startAt: index)
                        }
                    }
                }
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(album.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { model.queueJellyfinNext(tracks) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                    Button { model.queueJellyfinLater(tracks) } label: { Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
                    Button { addingToPlaylist = true } label: { Label("Add to Playlist…", systemImage: "text.badge.plus") }
                    Button { toggleFavorite() } label: {
                        jellyfin.isFavorite(album) ? Label("Remove from Library Favourites", systemImage: "heart.slash")
                            : Label("Favourite Album", systemImage: "heart")
                    }
                } label: { Image(systemName: "ellipsis") }
                    .disabled(tracks.isEmpty)
                    .accessibilityLabel("Album options")
            }
        }
        .sheet(isPresented: $addingToPlaylist) { AddToPlaylistSheet(items: tracks) }
        .task(id: album.id) {
            do { tracks = try await jellyfin.tracks(of: album) } catch { failure = error.localizedDescription }
        }
    }

    private var header: some View {
        let card = jellyfin.album(album)
        let layout = sizeClass == .regular ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        return layout {
            RemoteArtwork(url: card.artwork, cornerRadius: 14, hue: card.hue)
                .frame(width: 220, height: 220)
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(text: "Album", color: Palette.highlight)
                Text(album.name).font(.zed(30, .heavy)).tracking(-0.8).foregroundStyle(Palette.textPrimary)
                if let artist = album.albumArtists?.first {
                    NavigationLink(value: AudioRoute.jellyfinArtistID(artist.id)) {
                        Text(card.artist).font(.zed(17, .semibold)).foregroundStyle(Palette.accent)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(card.artist).font(.zed(17, .semibold)).foregroundStyle(Palette.accent)
                }
                Text([album.productionYear.map(String.init), "\(tracks.count) songs", totalTime > 0 ? JellyfinConnection.duration(totalTime) : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.zCaption).foregroundStyle(Palette.textTertiary)
                HStack(spacing: 11) {
                    PrimaryButton(title: "Play") { model.playJellyfinTracks(tracks) }
                    GlassButton(title: "Shuffle", systemImage: "shuffle") { model.playJellyfinTracks(tracks, shuffled: true) }
                    GlassButton(title: "Mix", systemImage: "dot.radiowaves.left.and.right") { model.startInstantMix(from: album) }
                }
                .disabled(tracks.isEmpty)
                .padding(.top, 10)
            }
        }
    }

    private func toggleFavorite() {
        Task {
            do { try await jellyfin.toggleFavorite(album) } catch { model.playbackError = error.localizedDescription }
        }
    }
}
