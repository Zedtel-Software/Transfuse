import SwiftUI

/// "See All" for a Jellyfin library: every movie or show, paged, with sort and filters.
struct JellyfinBrowse: Hashable {
    /// Jellyfin item type: Movie or Series.
    var type: String

    var title: String { type == "Series" ? "Shows" : "Movies" }
}

struct JellyfinBrowseView: View {
    var browse: JellyfinBrowse

    enum Sort: String, CaseIterable, Identifiable {
        case name = "Name", added = "Date Added", released = "Release Date", rating = "Rating", runtime = "Runtime"
        var id: String { rawValue }

        var sortBy: [String] {
            switch self {
            case .name: ["SortName"]
            case .added: ["DateCreated", "SortName"]
            case .released: ["PremiereDate", "ProductionYear", "SortName"]
            case .rating: ["CommunityRating", "SortName"]
            case .runtime: ["Runtime", "SortName"]
            }
        }
        /// Newest, best and longest first; names A–Z.
        var descending: Bool { self != .name }
    }

    enum Show: String, CaseIterable, Identifiable {
        case all = "All", unwatched = "Unwatched", myList = "My List"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var items: [JellyfinItem] = []
    @State private var total = 0
    @State private var loading = false
    @State private var failure: String?
    @State private var sort: Sort = .name
    @State private var show: Show = .all
    @State private var genre: String?
    @State private var genres: [String] = []
    /// The sort and filters `items` was loaded with.
    @State private var loadedFilters: [String]?

    private static let pageSize = 60
    private var jellyfin: JellyfinConnection { model.jellyfin }
    private var filters: [String] { [sort.rawValue, show.rawValue, genre ?? ""] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !genres.isEmpty { genreChips }
                Text(summary).font(.mono(11)).tracking(1).foregroundStyle(Palette.textTertiary)
                    .padding(.horizontal, 20)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 16)], alignment: .leading, spacing: 18) {
                    ForEach(items) { item in
                        NavigationLink(value: item) { PosterCard(movie: jellyfin.movie(item)) }
                            .buttonStyle(.plain)
                            .onAppear { if item.id == items.last?.id { Task { await loadMore() } } }
                    }
                }
                .padding(.horizontal, 20)
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                } else if items.isEmpty && failure == nil {
                    Text(show == .all && genre == nil ? "Nothing here yet." : "Nothing matches these filters.")
                        .font(.zed(14)).foregroundStyle(Palette.textSecondary).padding(.horizontal, 20)
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
                        .padding(.horizontal, 20)
                }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(browse.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Show", selection: $show) {
                        ForEach(Show.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label("Sort and Filter", systemImage: "line.3.horizontal.decrease")
                }
            }
        }
        .task(id: browse) {
            genres = (try? await jellyfin.genres(of: browse.type)) ?? []
        }
        .task(id: filters) {
            await reload()
        }
        .refreshable { await reload() }
    }

    private var summary: String {
        let noun = browse.type == "Series" ? (total == 1 ? "SHOW" : "SHOWS") : (total == 1 ? "MOVIE" : "MOVIES")
        return "\(total) \(noun) · \(sort.rawValue.uppercased())"
    }

    private var genreChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All Genres", selected: genre == nil) { genre = nil }
                ForEach(genres, id: \.self) { name in
                    chip(name, selected: genre == name) { genre = genre == name ? nil : name }
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.zed(13, .semibold))
                .foregroundStyle(selected ? Palette.textPrimary : Palette.textSecondary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(selected ? Palette.highlight.opacity(0.22) : Palette.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Palette.highlight.opacity(0.6) : Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func query(from start: Int, limit: Int = pageSize) -> JellyfinQuery {
        JellyfinQuery(includeItemTypes: [browse.type], sortBy: sort.sortBy, sortOrder: sort.descending ? "Descending" : "Ascending",
                      limit: limit, startIndex: start, isFavorite: show == .myList ? true : nil,
                      isPlayed: show == .unwatched ? false : nil, genres: genre.map { [$0] } ?? [])
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        // This also runs on coming back from a title page. Fetching only the first page then would shrink the grid
        // below the scroll position and leave the screen blank, so fetch as many as were there.
        let wanted = filters
        let count = wanted == loadedFilters ? max(items.count, Self.pageSize) : Self.pageSize
        do {
            let page = try await jellyfin.browse(query(from: 0, limit: count))
            items = page.items
            loadedFilters = wanted
            total = page.totalRecordCount ?? page.items.count
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !loading, items.count < total else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await jellyfin.browse(query(from: items.count))
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            total = page.totalRecordCount ?? total
        } catch {
            failure = error.localizedDescription
        }
    }
}
