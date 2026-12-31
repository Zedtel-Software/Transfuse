import SwiftUI

/// Where a Jellyfin poster leads: a series' episodes, or a film's page.
struct JellyfinItemDestination: View {
    var item: JellyfinItem

    var body: some View {
        if item.type == "Series" {
            JellyfinSeriesView(series: item)
        } else {
            JellyfinMovieView(movie: item)
        }
    }
}

/// A Jellyfin film: backdrop, play / resume, My List, watched, overview, cast and crew,
/// and More Like This.
struct JellyfinMovieView: View {
    var movie: JellyfinItem

    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    /// The full item (cast, studios, trailers) once loaded.
    @State private var details: JellyfinItem?
    @State private var similar: [JellyfinItem] = []

    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var item: JellyfinItem { details ?? movie }
    private var cast: [JellyfinPerson] { (item.people ?? []).filter { $0.type == "Actor" || $0.type == "GuestStar" } }
    private var directors: [String] { (item.people ?? []).filter { $0.type == "Director" }.map(\.name) }
    private var writers: [String] { (item.people ?? []).filter { $0.type == "Writer" }.map(\.name) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeroBackdrop(height: sizeClass == .regular ? 400 : 460, image: jellyfin.backdropURL(item)) { header }
                VStack(alignment: .leading, spacing: 22) {
                    if let tagline = item.taglines?.first, !tagline.isEmpty {
                        Text(tagline).font(.zed(17, .semibold)).foregroundStyle(Palette.textPrimary)
                    }
                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview).font(.zed(15)).lineSpacing(5).foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: 680, alignment: .leading)
                    }
                    facts
                    if !cast.isEmpty { castRail }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                if !similar.isEmpty {
                    Rail(title: "More Like This", items: similar, spacing: 16) { other in
                        NavigationLink(value: other) { PosterCard(movie: jellyfin.movie(other)) }
                            .buttonStyle(.plain)
                    }
                    .padding(.top, 26)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .background(Palette.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(movie.id)|\(jellyfin.stopsReported)") {
            details = try? await jellyfin.details(movie)
            similar = ((try? await jellyfin.similar(to: movie)) ?? []).filter { $0.type == "Movie" || $0.type == "Series" }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(text: item.resumePosition > 0 && !item.isPlayed ? "Continue Watching" : "Film", color: Palette.highlight)
                .padding(.bottom, 12)
            Text(item.name).font(.zHero).tracking(-1.2).lineLimit(3).foregroundStyle(Palette.textPrimary).padding(.bottom, 12)
            HStack(spacing: 9) {
                Text(JellyfinConnection.meta(item)).font(.zed(14, .semibold)).foregroundStyle(Palette.textSecondary)
                if let rating = item.officialRating { FormatChip(text: rating) }
                if let score = item.communityRating {
                    Label(String(format: "%.1f", score), systemImage: "star.fill")
                        .font(.zed(13, .semibold)).foregroundStyle(Palette.Zedtel.gold)
                }
                if item.isPlayed {
                    Label("Watched", systemImage: "checkmark.circle.fill").font(.zed(13, .semibold)).foregroundStyle(Palette.success)
                }
            }
            .padding(.bottom, 12)
            if let genres = item.genres, !genres.isEmpty {
                Text(genres.prefix(3).joined(separator: " · ")).font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.bottom, 14)
            }
            if item.resumePosition > 0 && item.runtime > 0 && !item.isPlayed {
                HStack(spacing: 12) {
                    ProgressTrack(value: item.progress, height: 5, glow: true)
                    Text("\(JellyfinConnection.duration(item.runtime - item.resumePosition)) left")
                        .font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: 420)
                .padding(.bottom, 16)
            }
            HStack(spacing: 11) {
                PrimaryButton(title: item.resumePosition > 0 && !item.isPlayed ? "Resume" : "Play") { model.playJellyfin(item) }
                if item.resumePosition > 0 && !item.isPlayed {
                    GlassButton(title: "From Start", systemImage: "backward.end") { model.playJellyfin(item, fromStart: true) }
                }
                GlassButton(title: "My List", systemImage: jellyfin.isFavorite(item) ? "checkmark" : "plus") { toggleFavorite() }
                DownloadButton(item: item)
                Menu {
                    Button { setPlayed(!item.isPlayed) } label: {
                        item.isPlayed ? Label("Mark as Unwatched", systemImage: "eye.slash") : Label("Mark as Watched", systemImage: "eye")
                    }
                    if let trailer = item.remoteTrailers?.first, let url = URL(string: trailer.url) {
                        Button { openURL(url) } label: { Label("Watch Trailer", systemImage: "film") }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .accessibilityLabel("More")
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
    }

    @ViewBuilder private var facts: some View {
        let rows: [(String, String)] = [
            ("Director", directors.joined(separator: ", ")),
            ("Writers", writers.prefix(3).joined(separator: ", ")),
            ("Studio", (item.studios ?? []).prefix(2).map(\.name).joined(separator: ", ")),
            ("Runtime", item.runtime > 0 ? JellyfinConnection.duration(item.runtime) : ""),
        ].filter { !$0.1.isEmpty }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows, id: \.0) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.0).font(.zed(13)).foregroundStyle(Palette.textTertiary).frame(width: 74, alignment: .leading)
                        Text(row.1).font(.zed(14)).foregroundStyle(Palette.textPrimary)
                    }
                }
            }
        }
    }

    private var castRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Cast")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(cast.prefix(20), id: \.id) { person in
                        VStack(spacing: 6) {
                            RemoteArtwork(url: jellyfin.personImageURL(person), label: String(person.name.prefix(1)), cornerRadius: 40,
                                          hue: JellyfinConnection.hue(person.name))
                                .frame(width: 76, height: 76)
                            Text(person.name).font(.zed(12.5, .semibold)).foregroundStyle(Palette.textPrimary).lineLimit(2)
                            if let role = person.role, !role.isEmpty {
                                Text(role).font(.zed(11.5)).foregroundStyle(Palette.textTertiary).lineLimit(2)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .frame(width: 92)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func toggleFavorite() {
        Task {
            do { try await jellyfin.toggleFavorite(item) } catch { model.playbackError = error.localizedDescription }
        }
    }

    private func setPlayed(_ played: Bool) {
        Task {
            do {
                try await jellyfin.setPlayed(item, played)
                details = try? await jellyfin.details(movie)
            } catch {
                model.playbackError = error.localizedDescription
            }
        }
    }
}
