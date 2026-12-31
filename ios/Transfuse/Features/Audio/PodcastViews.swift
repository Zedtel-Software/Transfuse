import SwiftUI
import UniformTypeIdentifiers

/// Where the Podcasts section links to.
enum PodcastRoute: Hashable {
    case show(PodcastShow)
    /// A search result or chart entry, read before following.
    case preview(URL)
    case search
}

struct PodcastDestination: View {
    var route: PodcastRoute

    var body: some View {
        switch route {
        case .show(let show): PodcastShowView(show: show)
        case .preview(let url): PodcastPreviewView(feedURL: url)
        case .search: PodcastSearchView()
        }
    }
}

// MARK: - Audio tab section

/// The Podcasts section of the Audio tab: in progress, following, latest episodes and Apple's
/// top shows.
struct PodcastsSection: View {
    @Environment(AppModel.self) private var model
    @State private var top: [PodcastSearchResult] = []
    @State private var adding = false

    private var library: PodcastLibrary { model.podcasts }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 10) {
                NavigationLink(value: PodcastRoute.search) {
                    Label("Search Podcasts", systemImage: "magnifyingglass")
                        .font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                }
                .buttonStyle(.plain)
                GlassCircleButton(systemImage: "plus", size: 44, label: "Add a podcast") { adding = true }
            }
            .padding(.horizontal, 20)

            if !library.inProgress.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Continue Listening")
                    ForEach(library.inProgress.prefix(3)) { episode in
                        PodcastEpisodeRow(episode: episode, showsShow: true)
                    }
                }
                .padding(.horizontal, 20)
            }

            if library.shows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Follow a podcast").font(.zed(18, .bold)).foregroundStyle(Palette.textPrimary)
                    Text("Search Apple Podcasts, paste an RSS link, or import an OPML file from another app.")
                        .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                }
                .padding(.horizontal, 20)
            } else {
                Rail(title: "Following", tag: "\(library.shows.count)", items: library.shows, spacing: 16, seeAll: true) { show in
                    NavigationLink(value: PodcastRoute.show(show)) { PodcastShowCard(title: show.title, author: show.author, artwork: show.artwork) }
                        .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionHeader(title: "Latest Episodes")
                        if library.isRefreshing { ProgressView().controlSize(.small) }
                    }
                    ForEach(library.latest(limit: 12)) { episode in
                        PodcastEpisodeRow(episode: episode, showsShow: true)
                    }
                }
                .padding(.horizontal, 20)
            }

            if !top.isEmpty {
                Rail(title: "Top Podcasts", tag: model.podcastDirectory.country.uppercased(), items: top, spacing: 16) { result in
                    if let feed = result.feedUrl {
                        NavigationLink(value: PodcastRoute.preview(feed)) {
                            PodcastShowCard(title: result.collectionName, author: result.artistName ?? "", artwork: result.artwork)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .task {
            await library.refresh()
            if top.isEmpty { top = (try? await model.podcastDirectory.top(limit: 20)) ?? [] }
        }
        .sheet(isPresented: $adding) { AddPodcastSheet() }
    }
}

struct PodcastShowCard: View {
    var title: String
    var author: String
    var artwork: URL?
    var size: CGFloat = 140

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteArtwork(url: artwork, label: String(title.prefix(1)), cornerRadius: 14, hue: JellyfinConnection.hue(title))
                .frame(width: size, height: size)
            Text(title).font(.zed(14, .semibold)).lineLimit(2).foregroundStyle(Palette.textPrimary).padding(.top, 8)
            if !author.isEmpty {
                Text(author).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary).padding(.top, 2)
            }
        }
        .frame(width: size, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Episodes

/// An episode: date, title, notes, length or time left, played state; tap plays, menu queues.
struct PodcastEpisodeRow: View {
    var episode: PodcastItem
    var showsShow = false

    @Environment(AppModel.self) private var model

    private var library: PodcastLibrary { model.podcasts }
    private var playing: Bool { model.audio.currentPodcast?.id == episode.id }

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            RemoteArtwork(url: episode.artwork, cornerRadius: 11, hue: JellyfinConnection.hue(episode.feedURL.absoluteString))
                .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(meta).font(.mono(10)).tracking(0.8).lineLimit(1).foregroundStyle(Palette.textTertiary)
                Text(episode.title).font(.zed(15, .semibold)).lineLimit(2)
                    .foregroundStyle(playing ? Palette.accent : library.isPlayed(episode) ? Palette.textSecondary : Palette.textPrimary)
                if !episode.summary.isEmpty {
                    Text(episode.summary).font(.zCaption).lineLimit(2).foregroundStyle(Palette.textSecondary)
                }
                HStack(spacing: 8) {
                    Button { play() } label: {
                        Image(systemName: playing && model.audio.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9))
                            .frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(Palette.textTertiary, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    // The whole row is the button for VoiceOver.
                    .accessibilityHidden(true)
                    Text(timeText).font(.zed(11.5)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                    if library.fraction(episode) > 0 {
                        ProgressTrack(value: library.fraction(episode), height: 3).frame(maxWidth: 70)
                    }
                    if library.isPlayed(episode) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Palette.success)
                            .accessibilityLabel("Played")
                    }
                }
                .foregroundStyle(Palette.textPrimary)
                .padding(.top, 3)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(playing ? Palette.accent.opacity(0.5) : Palette.stroke, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { play() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(playing && model.audio.isPlaying ? "Pauses" : "Plays the episode")
        .accessibilityAction { play() }
        .contextMenu {
            Button { model.queuePodcastNext(episode) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
            Button { model.queuePodcastLater(episode) } label: { Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
            Button { library.setPlayed(episode, !library.isPlayed(episode)) } label: {
                library.isPlayed(episode) ? Label("Mark as Unplayed", systemImage: "circle") : Label("Mark as Played", systemImage: "checkmark.circle")
            }
        }
    }

    private var meta: String {
        var parts: [String] = []
        if showsShow, let show = library.show(for: episode) { parts.append(show.title.uppercased()) }
        if let date = episode.published { parts.append(date.formatted(.dateTime.month(.abbreviated).day()).uppercased()) }
        if let label = episode.episodeLabel { parts.append(label) }
        if let type = episode.episodeType, type != "full" { parts.append(type.uppercased()) }
        return parts.joined(separator: " · ")
    }

    private var timeText: String {
        guard let duration = episode.duration else { return library.isPlayed(episode) ? "Played" : "" }
        let resume = library.resumePosition(episode)
        return resume > 0 ? "\(JellyfinConnection.duration(duration - resume)) left" : JellyfinConnection.duration(duration)
    }

    private func play() {
        if playing { model.audio.toggle() } else { model.playPodcast(episode) }
    }
}

// MARK: - Show

/// A followed show: art, about, Follow, and its episodes (serial shows oldest first).
struct PodcastShowView: View {
    var show: PodcastShow
    /// A feed read for preview (not followed yet).
    var previewEpisodes: [PodcastItem]? = nil
    var previewFeed: PodcastFeed? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var expanded = false
    @State private var hidePlayed = false
    @State private var failure: String?
    @State private var confirmingUnfollow = false

    private var library: PodcastLibrary { model.podcasts }
    private var following: Bool { library.isFollowing(show.feedURL) }
    private var episodes: [PodcastItem] {
        let all = following ? library.episodes(of: show) : previewEpisodes ?? []
        let sorted = show.isSerial ? all.sorted { ($0.published ?? .distantPast) < ($1.published ?? .distantPast) } : all
        return hidePlayed ? sorted.filter { !library.isPlayed($0) } : sorted
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .bottom, spacing: 18) {
                    RemoteArtwork(url: show.artwork, label: String(show.title.prefix(1)), cornerRadius: 18, hue: JellyfinConnection.hue(show.title))
                        .frame(width: 140, height: 140)
                        .shadow(color: .black.opacity(0.3), radius: 18, y: 12)
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(text: show.categories.first ?? "Podcast", color: Palette.highlight)
                        Text(show.title).font(.zed(26, .heavy)).tracking(-0.6).lineLimit(3).foregroundStyle(Palette.textPrimary)
                        if !show.author.isEmpty { Text(show.author).font(.zed(14, .semibold)).foregroundStyle(Palette.accent) }
                    }
                }
                .padding(.top, 8)

                HStack(spacing: 11) {
                    if let first = episodes.first(where: { !library.isPlayed($0) }) ?? episodes.first {
                        PrimaryButton(title: show.isSerial ? "Start" : "Latest") { model.playPodcast(first) }
                    }
                    if following {
                        GlassButton(title: "Following", systemImage: "checkmark") { confirmingUnfollow = true }
                    } else {
                        GlassButton(title: "Follow", systemImage: "plus") { follow() }
                    }
                }

                if following && !model.server.exits.isEmpty {
                    ExitPicker(selection: library.route(for: show), exits: model.server.exits) { exit in
                        library.setRoute(exit, for: show)
                        Task { await library.refresh() }
                    }
                }
                if !show.summary.isEmpty {
                    Text(show.summary).font(.zed(14.5)).lineSpacing(4).foregroundStyle(Palette.textSecondary)
                        .lineLimit(expanded ? nil : 4)
                        .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
                        .accessibilityHint(expanded ? "" : "Shows the full description")
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                } else if let error = library.failures[show.id] {
                    Label("Couldn't refresh: \(error)", systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.textTertiary)
                }

                HStack {
                    SectionHeader(title: "Episodes", tag: "\(episodes.count)")
                    Toggle("Hide Played", isOn: $hidePlayed).toggleStyle(.button).font(.zed(12.5, .semibold))
                }
                LazyVStack(spacing: 10) {
                    ForEach(episodes) { PodcastEpisodeRow(episode: $0) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await library.refresh() }
        .confirmationDialog("Unfollow “\(show.title)”?", isPresented: $confirmingUnfollow, titleVisibility: .visible) {
            Button("Unfollow", role: .destructive) {
                library.unfollow(show)
                dismiss()
            }
        } message: {
            Text("Its episodes leave Latest Episodes. Listening progress is kept in case you follow it again.")
        }
    }

    private func follow() {
        Task {
            do {
                if let previewFeed { try await library.follow(previewFeed) } else { try await library.follow(address: show.feedURL.absoluteString) }
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// Reads a feed from search or the charts and shows it before following.
struct PodcastPreviewView: View {
    var feedURL: URL

    @Environment(AppModel.self) private var model
    @State private var feed: PodcastFeed?
    @State private var failure: String?

    var body: some View {
        Group {
            if let show = model.podcasts.shows.first(where: { $0.feedURL == feedURL }) {
                PodcastShowView(show: show)
            } else if let feed {
                PodcastShowView(show: feed.show, previewEpisodes: feed.episodes, previewFeed: feed)
            } else if let failure {
                ContentUnavailableView("Can't open this podcast", systemImage: "antenna.radiowaves.left.and.right.slash", description: Text(failure))
            } else {
                ProgressView("Reading the feed…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .task(id: feedURL) {
            guard !model.podcasts.isFollowing(feedURL) else { return }
            do { feed = try await model.podcasts.preview(feedURL) } catch { failure = error.localizedDescription }
        }
    }
}

// MARK: - Search & adding

/// Apple Podcasts search; results open a preview.
struct PodcastSearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [PodcastSearchResult] = []
    @State private var searching = false
    @State private var failure: String?

    var body: some View {
        List {
            if let url = PodcastLibrary.feedURL(from: query), query.contains("/") {
                NavigationLink(value: PodcastRoute.preview(url)) {
                    Label("Open feed \(url.host ?? url.absoluteString)", systemImage: "link")
                }
            }
            ForEach(results) { result in
                if let feed = result.feedUrl {
                    NavigationLink(value: PodcastRoute.preview(feed)) {
                        HStack(spacing: 12) {
                            RemoteArtwork(url: result.artwork, cornerRadius: 10, hue: JellyfinConnection.hue(result.collectionName))
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.collectionName).font(.zed(15, .semibold)).lineLimit(2)
                                Text([result.artistName, result.primaryGenreName].compactMap { $0 }.joined(separator: " · "))
                                    .font(.zCaption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if model.podcasts.isFollowing(feed) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success).accessibilityLabel("Following")
                            }
                        }
                    }
                }
            }
            if let failure {
                Text(failure).font(.zCaption).foregroundStyle(Palette.live)
            } else if !query.isEmpty && results.isEmpty && !searching {
                Text("No podcasts match “\(query)”.").foregroundStyle(Palette.textSecondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Search Podcasts")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Shows, people, topics or an RSS link")
        .overlay { if searching { ProgressView() } }
        .task(id: query) {
            let term = query.trimmingCharacters(in: .whitespaces)
            guard term.count >= 2, !term.contains("/") else { results = []; failure = nil; return }
            try? await Task.sleep(for: .milliseconds(400)) // Apple allows ≈20 searches a minute
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            do {
                results = try await model.podcastDirectory.search(term)
                failure = nil
            } catch {
                if !Task.isCancelled { failure = "Search isn't available right now. \(error.localizedDescription)" }
            }
        }
    }
}

/// Follow by RSS link, or import / export OPML.
struct AddPodcastSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var working = false
    @State private var message: String?
    @State private var importing = false

    private var library: PodcastLibrary { model.podcasts }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/feed.xml", text: $address)
                        .keyboardType(.URL).textContentType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.go).onSubmit(follow)
                    Button {
                        follow()
                    } label: {
                        if working { ProgressView() } else { Text("Follow") }
                    }
                    .disabled(PodcastLibrary.feedURL(from: address) == nil || working)
                } header: {
                    Text("RSS Feed")
                } footer: {
                    Text("Any podcast's RSS link works, including private and premium feeds.")
                }
                Section("Other Apps") {
                    Button { importing = true } label: { Label("Import OPML…", systemImage: "square.and.arrow.down") }
                    if !library.shows.isEmpty {
                        ShareLink(item: OPMLFile(text: library.exportOPML()), preview: SharePreview("Transfuse Podcasts.opml")) {
                            Label("Export OPML", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                if let message {
                    Text(message).font(.zCaption).foregroundStyle(Palette.textSecondary)
                }
            }
            .navigationTitle("Add a Podcast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "opml") ?? .xml, .xml]) { result in
                guard case .success(let url) = result else { return }
                importOPML(url)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func follow() {
        guard PodcastLibrary.feedURL(from: address) != nil else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let show = try await library.follow(address: address)
                message = "Following \(show.title)."
                address = ""
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func importOPML(_ url: URL) {
        working = true
        Task {
            defer { working = false }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = "Couldn't read that file."
                return
            }
            let result = await library.importOPML(data)
            message = "Followed \(result.added) podcast\(result.added == 1 ? "" : "s")" + (result.failed > 0 ? "; \(result.failed) feed\(result.failed == 1 ? "" : "s") didn't load." : ".")
        }
    }
}

/// OPML export for the share sheet.
struct OPMLFile: Transferable {
    var text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "opml") ?? .xml) { Data($0.text.utf8) }
            .suggestedFileName("Transfuse Podcasts.opml")
    }
}

// MARK: - Player

/// Podcast Now Playing on the real episode: scrubber, ±15/30 s, speed, sleep, and notes,
/// chapters and transcript panes (Podcasting 2.0).
struct LivePodcastPlayerView: View {
    var episode: PodcastItem

    enum Pane: String, CaseIterable, Identifiable {
        case notes = "Notes", chapters = "Chapters", transcript = "Transcript", ads = "Ads"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pane: Pane = .notes
    @State private var chapters: [PodcastChapters.Chapter] = []
    @State private var transcript: [TranscriptCue] = []
    @State private var loadingTranscript = true
    @State private var query = ""
    @State private var searching = false
    @State private var showsSleep = false
    @AppStorage("autoSkipAds") private var autoSkipAds = false

    private var show: PodcastShow? { model.podcasts.show(for: episode) }
    private var duration: TimeInterval { max(model.audio.duration, episode.duration ?? 0, 1) }
    private var panes: [Pane] {
        [.notes] + (chapters.isEmpty ? [] : [.chapters]) + [.transcript]
            + (model.audio.ads.isEmpty ? [] : [.ads])
    }
    private var activeChapter: Int? { chapters.lastIndex { $0.startTime <= model.audioPosition + 0.5 } }
    private var activeCue: Int? { transcript.lastIndex { $0.start <= model.audioPosition + 0.5 } }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack {
                GlassCircleButton(systemImage: "chevron.down", size: 36, label: "Close") { dismiss() }
                Spacer()
                Eyebrow(text: ["Podcast", episode.episodeLabel].compactMap { $0 }.joined(separator: " · "), color: Palette.accent, size: 10)
                Spacer()
                if pane == .transcript, !transcript.isEmpty {
                    GlassCircleButton(systemImage: "magnifyingglass", size: 36, label: "Search transcript") { searching.toggle() }
                } else {
                    Color.clear.frame(width: 36, height: 36)
                }
            }
            .padding(.top, 12)

            HStack(spacing: 15) {
                RemoteArtwork(url: episode.artwork ?? show?.artwork, cornerRadius: 16, hue: 190)
                    .frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.4), radius: 17, y: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title).font(.zed(19, .bold)).tracking(-0.4).lineLimit(3).foregroundStyle(Palette.textPrimary)
                    Text(show?.title ?? "").font(.zed(14)).foregroundStyle(Palette.textSecondary)
                    if let chapter = activeChapter.map({ chapters[$0] }), let title = chapter.title {
                        Text(title).font(.zed(12.5, .semibold)).lineLimit(1).foregroundStyle(Palette.accent)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 24)

            VStack(spacing: 8) {
                Slider(value: $model.audioPosition, in: 0...duration).tint(Palette.accent)
                HStack {
                    Text(model.audioPosition.clock)
                    Spacer()
                    if model.audio.isLoading { ProgressView().controlSize(.mini) }
                    Spacer()
                    Text("-" + ((duration - model.audioPosition) / model.audio.rate).clock)
                }
                .font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
            }
            .padding(.top, 22)

            HStack {
                skip(-15)
                Spacer()
                Button { model.audio.toggle() } label: {
                    Image(systemName: model.audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Palette.primaryButtonText)
                        .frame(width: 70, height: 70)
                        .background(Palette.primaryButtonFill, in: Circle())
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.audio.isPlaying ? "Pause" : "Play")
                Spacer()
                skip(30)
            }
            .padding(.horizontal, 30)
            .padding(.top, 14)

            HStack(spacing: 10) {
                Menu {
                    ForEach([0.75, 1, 1.25, 1.5, 1.75, 2, 2.5], id: \.self) { value in
                        Button(String(format: "%g× Speed", value)) { model.audio.rate = value }
                    }
                } label: {
                    Text(String(format: "%g× Speed", model.audio.rate))
                        .font(.zed(14, .bold))
                        .foregroundStyle(Palette.accent)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(Palette.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.accent.opacity(0.35), lineWidth: 1))
                }
                if let ad = model.audio.offeredAd {
                    Button("Skip Ad") { model.audio.seek(to: ad.end_time) }
                        .font(.zed(14, .bold)).buttonStyle(.borderedProminent)
                }
                Button { showsSleep = true } label: {
                    Label(model.sleep.isActive ? "Sleep On" : "Sleep", systemImage: model.sleep.isActive ? "moon.zzz.fill" : "moon.zzz")
                        .font(.zed(13.5, .semibold))
                        .foregroundStyle(model.sleep.isActive ? Palette.accent : Palette.textPrimary)
                        .frame(maxWidth: .infinity).frame(height: 42)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(.top, 20)

            Picker("Pane", selection: $pane) {
                ForEach(panes) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.top, 22)
            if searching && pane == .transcript {
                TextField("Search transcript", text: $query).textFieldStyle(.roundedBorder).padding(.top, 10)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    switch pane {
                    case .notes: notes
                    case .chapters: chapterList
                    case .transcript: transcriptList
                    case .ads: adList
                    }
                }
                .onChange(of: activeCue) { _, cue in
                    if pane == .transcript, query.isEmpty, let cue { withAnimation { proxy.scrollTo(cue, anchor: .center) } }
                }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [Color.tile(hue: 190, brightness: 0.3).opacity(0.6), Palette.background], startPoint: .top, endPoint: .center).ignoresSafeArea()
        }
        .sheet(isPresented: $showsSleep) { SleepModeSheet(episodeRemaining: (duration - model.audioPosition) / model.audio.rate) }
        .task(id: episode.id) {
            pane = .notes
            chapters = (try? await model.podcasts.chapters(for: episode)) ?? []
        }
        // Asked again after each PinePods sync: the player can be open before the first one ends.
        .task(id: "\(model.pinepods.syncs) \(episode.id)") {
            loadingTranscript = true
            transcript = []
            // PinePods' own first: it was made from the copy it plays. Else the publisher's.
            let own = await model.pinepods.transcript(for: episode)
            let found = own.isEmpty ? (try? await model.podcasts.transcript(for: episode)) ?? [] : own
            guard !Task.isCancelled else { return }
            transcript = found
            loadingTranscript = false
        }
    }

    private func skip(_ seconds: Double) -> some View {
        Button { model.audio.skip(by: seconds) } label: {
            Image(systemName: seconds < 0 ? "gobackward.15" : "goforward.30").font(.system(size: 28))
                .foregroundStyle(Palette.textPrimary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(seconds < 0 ? "Back 15 seconds" : "Forward 30 seconds")
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let date = episode.published {
                Text(date.formatted(date: .long, time: .omitted)).font(.zCaption).foregroundStyle(Palette.textTertiary)
            }
            Text(episode.summary.isEmpty ? "No show notes for this episode." : episode.summary)
                .font(.zed(15)).lineSpacing(5).foregroundStyle(Palette.textSecondary).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }

    private var chapterList: some View {
        VStack(spacing: 0) {
            ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                Button { model.audio.seek(to: chapter.startTime) } label: {
                    HStack(spacing: 12) {
                        Circle().fill(Palette.accent).frame(width: 7, height: 7)
                            .shadow(color: Palette.accent, radius: 4)
                            .opacity(index == activeChapter ? 1 : 0)
                        Text(chapter.title ?? "Chapter \(index + 1)").font(.zed(14, .semibold)).lineLimit(2)
                            .foregroundStyle(Palette.textPrimary.opacity(0.9))
                        Spacer()
                        Text(chapter.startTime.clock).font(.zCaption).monospacedDigit().foregroundStyle(Palette.textTertiary)
                    }
                    .padding(.vertical, 9)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == activeChapter ? .isSelected : [])
            }
        }
    }

    private var adList: some View {
        VStack(alignment: .leading, spacing: 20) {
            Toggle("Auto-skip ads", isOn: $autoSkipAds).font(.zed(15, .semibold))
            Text("Off, you get a Skip Ad button. Times you correct here are always skipped, and stay on this device.")
                .font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
            ForEach(model.audio.ads) { ad in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(ad.segment.start_time.clock) – \(ad.segment.end_time.clock)")
                            .font(.zed(17, .semibold)).monospacedDigit()
                            .strikethrough(ad.rejected)
                        Spacer()
                        Button("Listen") {
                            model.audio.seek(to: max(ad.segment.start_time - 3, 0))
                            model.audio.play()
                        }
                    }
                    if !ad.rejected {
                        adEdge("Starts", ad, start: true)
                        adEdge("Ends", ad, start: false)
                    }
                    HStack(spacing: 18) {
                        if !ad.rejected { Button("Not an Ad") { model.audio.fixAd(ad.id, []) } }
                        if ad.corrected { Button("Undo My Changes") { model.audio.fixAd(ad.id, nil) } }
                    }
                }
                .font(.zed(13.5))
                .buttonStyle(.borderless)
            }
        }
        .tint(Palette.accent)
        .padding(.vertical, 8)
    }

    /// One end of an ad: a second either way, or wherever you're listening now.
    private func adEdge(_ label: String, _ ad: AudioPlayer.Ad, start: Bool) -> some View {
        let time = start ? ad.segment.start_time : ad.segment.end_time
        func set(_ new: TimeInterval) {
            let from = start ? min(max(new, 0), ad.segment.end_time - 1) : ad.segment.start_time
            let to = start ? ad.segment.end_time : max(new, ad.segment.start_time + 1)
            model.audio.fixAd(ad.id, [from, to])
        }
        return HStack(spacing: 14) {
            Text("\(label) \(time.clock)").monospacedDigit().foregroundStyle(Palette.textSecondary)
            Spacer()
            Button("−1s") { set(time - 1) }
            Button("+1s") { set(time + 1) }
            Button("Use current time") { set(model.audioPosition) }
        }
    }

    private var transcriptList: some View {
        let lines = Array(transcript.enumerated()).filter { query.isEmpty || $0.element.text.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(lines, id: \.offset) { index, line in
                let active = query.isEmpty && index == activeCue
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        if let speaker = line.speaker {
                            Text(speaker.uppercased()).font(.mono(10, .bold)).tracking(1).foregroundStyle(Palette.accent)
                        }
                        Text(line.start.clock).font(.zed(11)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                    }
                    Text(line.text)
                        .font(.zed(17, active ? .semibold : .regular))
                        .lineSpacing(5)
                        .foregroundStyle(active ? Palette.textPrimary : Palette.textPrimary.opacity(0.7))
                }
                .opacity(active || !query.isEmpty ? 1 : 0.6)
                .id(index)
                .contentShape(Rectangle())
                .onTapGesture { model.audio.seek(to: line.start) }
            }
            if transcript.isEmpty {
                if loadingTranscript || model.pinepods.syncing {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("No transcript for this episode.").font(.zed(15)).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if lines.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .padding(.vertical, 8)
    }
}
