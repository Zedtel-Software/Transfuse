import SwiftUI

/// Books library grid (design 3a iPad Books — Library).
struct BooksView: View {
    enum Shelf: String, CaseIterable, Identifiable {
        case reading = "Reading Now", discover = "Discover", collections = "Collections", finished = "Finished"
        var id: Self { self }
    }

    /// True when pushed from Library on iPhone (no own NavigationStack).
    var embedded = false

    @Environment(AppModel.self) private var model
    @State private var shelf: Shelf = .reading
    @State private var showsCalibre = false

    /// Real books once there's a library or anything on the shelf; the design sample otherwise.
    private var isLive: Bool { model.calibre.baseURL != nil || !model.shelf.books.isEmpty }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content.tabChrome() }
        }
    }

    private var books: [Book] {
        switch shelf {
        case .reading, .discover: MockData.books.filter { $0.progress < 1 }
        case .collections: MockData.books
        case .finished: MockData.books.filter { $0.progress >= 1 }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Books").font(.zLargeTitle).tracking(-0.6).foregroundStyle(Palette.textPrimary)
                Picker("Shelf", selection: $shelf) {
                    ForEach(Shelf.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                .padding(.top, 14)

                if isLive {
                    LiveBooksShelf(shelf: shelf, showsCalibre: $showsCalibre).padding(.top, 26)
                } else if shelf == .discover {
                    BooksDiscover().padding(.top, 26)
                } else {
                    Text(shelf.rawValue).font(.zTitle2).tracking(-0.4).foregroundStyle(Palette.textPrimary).padding(.top, 26)
                    Text("\(books.count) books · sorted by recent").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.top, 6)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 30)], alignment: .leading, spacing: 28) {
                        ForEach(books) { book in
                            Button { model.readingBook = book } label: { BookCover(book: book) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 24)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(embedded ? "Books" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: CatalogPage.self) { CalibreCatalogView(url: $0.url, title: $0.title) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsCalibre = true } label: { Image(systemName: "books.vertical") }
                    .accessibilityLabel("Calibre library")
            }
        }
        .sheet(isPresented: $showsCalibre) { CalibreConnectView() }
        .refreshable { await model.calibre.refresh() }
    }
}

/// The Books tab with a library: books on this device by shelf, and the Calibre catalog.
private struct LiveBooksShelf: View {
    var shelf: BooksView.Shelf
    @Binding var showsCalibre: Bool

    @Environment(AppModel.self) private var model
    @State private var selected: OPDSEntry?

    private var books: [ShelfBook] {
        switch shelf {
        case .reading: model.shelf.reading
        case .collections: model.shelf.all
        case .finished: model.shelf.finished
        case .discover: []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if shelf == .discover {
                if model.calibre.baseURL != nil {
                    CalibreCatalogView(embedded: true)
                } else {
                    connectPrompt
                }
            } else {
                if shelf == .reading, !model.calibre.newest.isEmpty {
                    SectionHeader(title: "New in \(model.calibre.name)")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 20) {
                            ForEach(model.calibre.newest) { entry in
                                Button { selected = entry } label: { OPDSBookCard(entry: entry).frame(width: 120) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollClipDisabled()
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
                Text(shelf.rawValue).font(.zTitle2).tracking(-0.4).foregroundStyle(Palette.textPrimary)
                Text(caption).font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.top, 6)
                if books.isEmpty {
                    Text(emptyText).font(.zed(14.5)).foregroundStyle(Palette.textSecondary).padding(.top, 18)
                    if model.calibre.baseURL == nil { connectPrompt.padding(.top, 18) }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 30)], alignment: .leading, spacing: 28) {
                        ForEach(books) { book in
                            Button { model.openBook = book } label: { ShelfBookCover(book: book) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(book.finished ? "Mark as Unread" : "Mark as Finished", systemImage: book.finished ? "arrow.uturn.backward" : "checkmark") {
                                        model.shelf.setFinished(book, !book.finished)
                                    }
                                    Button("Remove Download", systemImage: "trash", role: .destructive) { model.shelf.delete(book) }
                                }
                        }
                    }
                    .padding(.top, 24)
                }
            }
        }
        .sheet(item: $selected) { OPDSBookSheet(entry: $0) }
    }

    private var caption: String {
        let count = books.count == 1 ? "1 book" : "\(books.count) books"
        return shelf == .collections ? "\(count) on this device · newest first" : "\(count) · on this device"
    }

    private var emptyText: String {
        switch shelf {
        case .reading: "Books you start show up here. Find one in Discover."
        case .finished: "Books you finish show up here."
        default: "Books you download show up here."
        }
    }

    private var connectPrompt: some View {
        GroupCard {
            HStack(spacing: 14) {
                Image(systemName: "books.vertical.fill").font(.system(size: 22)).foregroundStyle(Palette.reading)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connect your Calibre library").font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                    Text("Browse, search and download books from Calibre's content server or any OPDS catalog.")
                        .font(.zCaption).foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
                Button("Connect") { showsCalibre = true }.buttonStyle(.glass)
            }
            .padding(16)
        }
        .frame(maxWidth: 560)
    }
}

/// A book on the shelf: its cover, reading progress, title and author.
struct ShelfBookCover: View {
    var book: ShelfBook

    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BookArtwork(local: model.shelf.coverURL(book), title: book.title)
                .overlay(alignment: .bottom) {
                    if book.progress > 0 && !book.finished { ThumbnailProgress(value: book.progress, tint: Palette.reading) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if book.finished {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.white, Palette.reading).padding(6)
                    }
                }
                .shadow(color: .black.opacity(0.25), radius: 17, y: 16)
            Text(book.title).font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 11)
            Text(book.author.isEmpty ? book.format : book.author)
                .font(.zCaption).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(book.finished ? Text("Finished") : book.progress > 0 ? Text("\(Int(book.progress * 100)) percent read") : Text(""))
    }
}

/// Books — Discover / store (design 4a): Editors' Pick banner and New & Trending.
struct BooksDiscover: View {
    @State private var sampled: Set<UUID> = []
    @State private var listed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ZStack(alignment: .leading) {
                ArtPlaceholder(cornerRadius: 18, hue: 35)
                LinearGradient(stops: [.init(color: Palette.readerPage.opacity(0.95), location: 0.3), .init(color: .clear, location: 0.85)], startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow(text: "Editors' Pick", color: Palette.reading).padding(.bottom, 12)
                    Text("The Salt Road").font(.zed(34, .heavy)).tracking(-0.8).foregroundStyle(Palette.textPrimary).padding(.bottom, 10)
                    Text("A cartographer retraces a trade route that no longer exists. New this week.")
                        .font(.zed(15)).lineSpacing(3).foregroundStyle(Palette.textSecondary).padding(.bottom, 18)
                    HStack(spacing: 10) {
                        PrimaryButton(title: "Get Sample", systemImage: "book") {}
                        GlassButton(title: listed ? "On Your List" : "Add to List", systemImage: listed ? "checkmark" : "plus") { listed.toggle() }
                    }
                }
                .frame(maxWidth: 460, alignment: .leading)
                .padding(.horizontal, 30)
                .padding(.vertical, 24)
            }
            .frame(minHeight: 210)

            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(title: "New & Trending")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 170), spacing: 22)], alignment: .leading, spacing: 22) {
                    ForEach(MockData.storeBooks) { book in
                        VStack(alignment: .leading, spacing: 0) {
                            ArtPlaceholder(cornerRadius: 10, hue: book.hue)
                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.14)).frame(width: 3) }
                                .overlay(alignment: .topTrailing) {
                                    if book.isNew {
                                        Text("NEW").font(.mono(8.5, .bold)).tracking(1)
                                            .foregroundStyle(Color(hex: 0x1A1409))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Palette.reading, in: RoundedRectangle(cornerRadius: 4))
                                            .padding(8)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .shadow(color: .black.opacity(0.25), radius: 15, y: 14)
                            Text(book.title).font(.zed(13, .semibold)).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 10)
                            Text(book.author).font(.zed(11.5)).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 2)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

struct BookCover: View {
    var book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtPlaceholder(cornerRadius: 10, hue: 40)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.14)).frame(width: 3) }
                .overlay(alignment: .bottom) {
                    if book.progress > 0 { ThumbnailProgress(value: book.progress, tint: Palette.reading) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 17, y: 16)
            Text(book.title).font(.zCardTitle).lineLimit(1).foregroundStyle(Palette.textPrimary).padding(.top, 11)
            Text(book.author).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(book.progress > 0 ? Text("\(Int(book.progress * 100)) percent read") : Text(""))
    }
}

#Preview {
    BooksView().environment(AppModel())
}
