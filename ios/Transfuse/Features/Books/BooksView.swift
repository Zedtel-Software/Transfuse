import SwiftUI

/// Books library grid (design 3a iPad Books — Library).
struct BooksView: View {
    enum Shelf: String, CaseIterable, Identifiable {
        case reading = "Reading Now", discover = "Discover", libraries = "Libraries", collections = "Collections", finished = "Finished"
        var id: Self { self }
    }

    /// True when pushed from Library on iPhone (no own NavigationStack).
    var embedded = false

    @Environment(AppModel.self) private var model
    @State private var shelf: Shelf = .reading
    @State private var showsCalibre = false

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content.tabChrome() }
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
                .frame(maxWidth: 520)
                .padding(.top, 14)

                LiveBooksShelf(shelf: shelf, showsCalibre: $showsCalibre).padding(.top, 26)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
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
    @State private var removing: ShelfBook?
    @State private var selected: OPDSEntry?

    private var books: [ShelfBook] {
        switch shelf {
        case .reading: model.shelf.reading
        case .collections: model.shelf.all
        case .finished: model.shelf.finished
        case .discover, .libraries: []
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if shelf == .discover || shelf == .libraries {
                if model.calibre.baseURL != nil {
                    CalibreCatalogView(embedded: true, librariesOnly: shelf == .libraries)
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
                                    Button("Remove Download", systemImage: "trash", role: .destructive) { removing = book }
                                }
                        }
                    }
                    .padding(.top, 24)
                }
            }
        }
        .sheet(item: $selected) { OPDSBookSheet(entry: $0) }
        .confirmationDialog("Remove “\(removing?.title ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { book in
            Button("Remove Download", role: .destructive) { model.shelf.delete(book) }
        } message: { _ in
            Text("The book is deleted from this device. Your place is kept for if you download it again.")
        }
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
