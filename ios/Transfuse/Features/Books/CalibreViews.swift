import SwiftUI
import UIKit

/// Settings › Sources › Calibre: the content server's address and sign-in.
struct CalibreConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var failure: String?

    private var calibre: CalibreConnection { model.calibre }

    var body: some View {
        NavigationStack {
            Form {
                if calibre.isConnected {
                    Section("Library") {
                        LabeledContent("Library", value: calibre.name)
                        LabeledContent("Address", value: calibre.baseURL?.absoluteString ?? "")
                        if let user = calibre.username { LabeledContent("User", value: user) }
                        LabeledContent("On this device", value: "\(model.shelf.books.count) books")
                    }
                    Section {
                        Button("Refresh") { Task { await calibre.refresh() } }
                        Button("Sign Out", role: .destructive) { calibre.disconnect() }
                    } footer: {
                        Text("Signing out keeps the books you downloaded.")
                    }
                } else {
                    Section {
                        TextField("books.local or https://books.example.com", text: $address)
                            .keyboardType(.URL).textContentType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    } header: {
                        Text("Content Server")
                    } footer: {
                        Text("In Calibre: Connect/share › Start Content server. Port 8080 is assumed. Other OPDS libraries (COPS, Kavita, Komga) work with their full catalog address.")
                    }
                    Section {
                        TextField("Username", text: $username).textContentType(.username).autocorrectionDisabled().textInputAutocapitalization(.never)
                        SecureField("Password", text: $password).textContentType(.password)
                    } header: {
                        Text("Sign In")
                    } footer: {
                        Text("Leave empty when the server doesn't require a user. Basic and Digest sign-in both work.")
                    }
                    if let failure {
                        Text(failure).font(.zCaption).foregroundStyle(Palette.live)
                    }
                }
            }
            .navigationTitle("Calibre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if !calibre.isConnected {
                    ToolbarItem(placement: .confirmationAction) {
                        if working { ProgressView() } else { Button("Connect", action: connect).disabled(CalibreConnection.catalogURL(address) == nil) }
                    }
                }
            }
            .onAppear {
                if address.isEmpty, let url = calibre.baseURL { address = url.absoluteString }
                if username.isEmpty { username = calibre.username ?? "" }
            }
        }
    }

    private func connect() {
        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                try await calibre.connect(to: address, username: username, password: password)
                password = ""
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// A cover from the library (behind its sign-in) or the shelf.
struct BookArtwork: View {
    var remote: URL? = nil
    var local: URL? = nil
    var title: String
    var cornerRadius: CGFloat = 10

    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    var body: some View {
        ArtPlaceholder(label: image == nil ? String(title.prefix(1)) : nil, cornerRadius: cornerRadius, hue: JellyfinConnection.hue(title))
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.14)).frame(width: 3) }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: remote ?? local) {
                if let local, let data = try? Data(contentsOf: local) {
                    image = UIImage(data: data)
                } else if let remote, let data = await model.calibre.image(remote) {
                    image = UIImage(data: data)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A catalog book in a grid: cover, title, author, and whether it's on the device.
struct OPDSBookCard: View {
    var entry: OPDSEntry

    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BookArtwork(remote: entry.cover ?? entry.thumbnail, title: entry.title)
                .shadow(color: .black.opacity(0.25), radius: 15, y: 12)
                .overlay(alignment: .topTrailing) {
                    if model.downloadingBooks.contains(entry.id) {
                        ProgressView().padding(8).background(.ultraThinMaterial, in: Circle()).padding(6)
                    } else if model.shelfBook(for: entry) != nil {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 20)).foregroundStyle(.white, Palette.reading)
                            .padding(6).accessibilityLabel("On this device")
                    }
                }
            Text(entry.title).font(.zed(13.5, .semibold)).lineLimit(2).foregroundStyle(Palette.textPrimary).padding(.top, 10)
            Text(entry.author).font(.zed(11.5)).lineLimit(1).foregroundStyle(Palette.textTertiary).padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One catalog page: sub-catalogs as rows, books as a grid; search, and more pages on scroll.
/// Sub-catalogs push `CatalogPage`, which the Books tab's stack resolves.
struct CalibreCatalogView: View {
    /// nil: the library's first page.
    var url: URL? = nil
    var title: String? = nil
    /// Inside the Books tab (no own title or search bar).
    var embedded = false
    /// Show the server's libraries instead of the ways to browse one.
    var librariesOnly = false

    @Environment(AppModel.self) private var model
    @State private var feed: OPDSFeed?
    @State private var entries: [OPDSEntry] = []
    @State private var next: URL?
    @State private var loadingMore = false
    @State private var failure: String?
    @State private var query = ""
    @State private var results: [OPDSEntry]?
    @State private var selected: OPDSEntry?

    private var calibre: CalibreConnection { model.calibre }
    private var navigation: [OPDSEntry] {
        let all = entries.filter { $0.acquisitions.isEmpty && $0.navigation != nil }
        guard embedded else { return all }
        let libraries = all.filter { $0.title.hasPrefix(Self.libraryPrefix) }
        guard librariesOnly else { return all.filter { !$0.title.hasPrefix(Self.libraryPrefix) } }
        // Calibre lists only the other libraries; put the one you're connected to first.
        var current: [OPDSEntry] = []
        if var first = libraries.first, let address = calibre.baseURL {
            first.id = "current"
            first.title = calibre.name
            first.summary = "The library you're connected to"
            first.navigation = address
            current = [first]
        }
        return current + libraries.map { entry in
            var entry = entry
            entry.title = String(entry.title.dropFirst(Self.libraryPrefix.count))
            entry.summary = ""
            return entry
        }
    }
    private static let libraryPrefix = "Library: "
    private var books: [OPDSEntry] { (results ?? entries).filter { !$0.acquisitions.isEmpty } }

    var body: some View {
        content
            .navigationTitle(embedded ? "" : (title ?? feed?.title ?? calibre.name))
            .sheet(item: $selected) { OPDSBookSheet(entry: $0) }
            .task(id: url) { await load() }
    }

    @ViewBuilder private var content: some View {
        let body = VStack(alignment: .leading, spacing: 18) {
            if embedded && !librariesOnly {
                TextField("Search \(calibre.name)", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.zCaption).foregroundStyle(Palette.live)
            }
            if results == nil && !navigation.isEmpty {
                GroupCard {
                    ForEach(Array(navigation.enumerated()), id: \.element.id) { index, entry in
                        NavigationLink(value: CatalogPage(url: entry.navigation!, title: entry.title)) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                                    if !entry.summary.isEmpty {
                                        Text(entry.summary).font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let results, results.isEmpty {
                Text("No books match “\(query)”.").foregroundStyle(Palette.textSecondary)
            }
            if !books.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 180), spacing: 22)], alignment: .leading, spacing: 24) {
                    ForEach(books) { entry in
                        Button { selected = entry } label: { OPDSBookCard(entry: entry) }
                            .buttonStyle(.plain)
                            .onAppear { if results == nil, entry.id == books.last?.id { Task { await loadMore() } } }
                    }
                }
            }
            if loadingMore || (feed == nil && failure == nil) {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
        if embedded {
            body
        } else {
            ScrollView { body.padding(20) }
                .background(Palette.background.ignoresSafeArea())
                .searchable(text: $query, prompt: "Search \(calibre.name)")
                .onSubmit(of: .search) { Task { await search() } }
                .onChange(of: query) { _, value in if value.isEmpty { results = nil } }
                .refreshable { await load() }
        }
    }

    private func load() async {
        // The first page is already loaded at connect: show it, then fetch it fresh.
        if url == nil, feed == nil, let root = calibre.root {
            feed = root
            entries = root.entries
            next = root.next
        }
        guard let address = url ?? calibre.baseURL else { return }
        do {
            let page = try await calibre.feed(address)
            feed = page
            entries = page.entries
            next = page.next
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let page = try? await calibre.feed(next) {
            let known = Set(entries.map(\.id))
            entries += page.entries.filter { !known.contains($0.id) }
            self.next = page.next
        }
    }

    private func search() async {
        let terms = query.trimmingCharacters(in: .whitespaces)
        guard !terms.isEmpty else { results = nil; return }
        do {
            results = try await calibre.search(terms).entries
        } catch {
            failure = error.localizedDescription
        }
    }
}

struct CatalogPage: Hashable {
    var url: URL
    var title: String
}

/// A catalog book: cover, description, formats, and Read (downloading it first).
struct OPDSBookSheet: View {
    var entry: OPDSEntry

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var onShelf: ShelfBook? { model.shelfBook(for: entry) }
    private var downloading: Bool { model.downloadingBooks.contains(entry.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .bottom, spacing: 18) {
                        BookArtwork(remote: entry.cover ?? entry.thumbnail, title: entry.title, cornerRadius: 12)
                            .frame(width: 130)
                            .shadow(color: .black.opacity(0.3), radius: 16, y: 12)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.title).font(.zed(24, .heavy)).tracking(-0.5).foregroundStyle(Palette.textPrimary)
                            Text(entry.author).font(.zed(15, .semibold)).foregroundStyle(Palette.reading)
                            Text(entry.acquisitions.map(\.format).joined(separator: " · ")).font(.zCaption).foregroundStyle(Palette.textTertiary)
                        }
                    }
                    HStack(spacing: 11) {
                        if downloading {
                            ProgressView().frame(height: 44)
                            Text("Downloading…").font(.zed(14)).foregroundStyle(Palette.textSecondary)
                        } else if entry.readable == nil {
                            Label("Needs an EPUB or PDF: convert it in Calibre.", systemImage: "info.circle")
                                .font(.zed(13.5)).foregroundStyle(Palette.textSecondary)
                        } else {
                            PrimaryButton(title: onShelf == nil ? "Download & Read" : "Read", systemImage: onShelf == nil ? "arrow.down" : "book") {
                                dismiss()
                                model.downloadAndRead(entry)
                            }
                            if let size = entry.readable?.length, onShelf == nil {
                                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.zCaption).foregroundStyle(Palette.textTertiary)
                            }
                        }
                    }
                    if !entry.summary.isEmpty {
                        Text(entry.summary).font(.zed(14.5)).lineSpacing(4).foregroundStyle(Palette.textSecondary).textSelection(.enabled)
                    }
                }
                .padding(22)
            }
            .background(Palette.background.ignoresSafeArea())
            .toolbar { CloseToolbar { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
