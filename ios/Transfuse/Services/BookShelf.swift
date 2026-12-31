import Foundation
import Observation

/// A book on this device (downloaded from Calibre or another OPDS library, or imported).
struct ShelfBook: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var author: String
    /// EPUB or PDF.
    var format: String
    /// Library it came from ("calibre Library"), for display.
    var source: String?
    var addedAt: Date = Date()
    var lastReadAt: Date? = nil
    /// Where you are: the spine chapter (EPUB) or page (PDF), and how far into it.
    var chapter: Int = 0
    var chapterFraction: Double = 0
    var chapterTitle: String? = nil
    var progress: Double = 0
    var finished = false

    var isEPUB: Bool { format.uppercased() == "EPUB" }
}

/// The books on this device and where you are in each. Files live in `directory/<id>/`:
/// the original file, an extracted copy of EPUBs for the reader, and the cover.
/// Foundation-only, so ios/Checks tests it on Linux.
@MainActor
@Observable
final class BookShelf {
    private(set) var books: [ShelfBook] = []

    let directory: URL
    private var listURL: URL { directory.appendingPathComponent("shelf.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Books", isDirectory: true)
        if let data = try? Data(contentsOf: listURL), let saved = try? JSONDecoder.shelf.decode([ShelfBook].self, from: data) {
            books = saved
        }
    }

    /// Being read: started, not finished, most recent first.
    var reading: [ShelfBook] {
        books.filter { $0.lastReadAt != nil && !$0.finished }.sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
    }

    var finished: [ShelfBook] { books.filter(\.finished) }

    /// Everything, newest additions first.
    var all: [ShelfBook] { books.sorted { $0.addedAt > $1.addedAt } }

    func book(_ id: String) -> ShelfBook? { books.first { $0.id == id } }

    /// Adds a downloaded file (moved into the shelf). EPUBs are checked and unpacked now, so a
    /// broken file fails here instead of in the reader. Re-adding the same id replaces it.
    @discardableResult
    func add(file: URL, id: String, title: String?, author: String?, format: String, source: String?, cover: Data? = nil) throws -> ShelfBook {
        let folder = folder(for: id)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let isEPUB = format.uppercased() == "EPUB"
        let original = folder.appendingPathComponent(isEPUB ? "book.epub" : "book.pdf")
        try FileManager.default.moveItem(at: file, to: original)

        var book = ShelfBook(id: id, title: title ?? "Untitled", author: author ?? "", format: isEPUB ? "EPUB" : "PDF", source: source)
        do {
            if isEPUB {
                let archive = try ZipArchive(try Data(contentsOf: original))
                let epub = try EPUBBook.open(archive)
                try archive.extract(to: folder.appendingPathComponent("content", isDirectory: true))
                if title == nil || title?.isEmpty == true { book.title = epub.title }
                if author == nil || author?.isEmpty == true { book.author = epub.author }
                if cover == nil, let path = epub.coverPath, let bytes = try? archive.contents(of: path) {
                    try Data(bytes).write(to: folder.appendingPathComponent("cover"))
                }
            }
            if let cover { try cover.write(to: folder.appendingPathComponent("cover")) }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        if let before = self.book(id) ?? removed[id] {
            book.lastReadAt = before.lastReadAt
            book.chapter = before.chapter
            book.chapterFraction = before.chapterFraction
            book.chapterTitle = before.chapterTitle
            book.progress = before.progress
            book.finished = before.finished
            removed[id] = nil
        }
        books.removeAll { $0.id == id }
        books.append(book)
        save()
        return book
    }

    /// Removes the file from this device; your place is remembered for if it comes back.
    func delete(_ book: ShelfBook) {
        if let saved = self.book(book.id), saved.lastReadAt != nil || saved.finished { removed[saved.id] = saved }
        try? FileManager.default.removeItem(at: folder(for: book.id))
        books.removeAll { $0.id == book.id }
        save()
    }

    private var removedURL: URL { directory.appendingPathComponent("removed.json") }

    /// Where you were in books that have been removed, by id.
    private var removed: [String: ShelfBook] {
        get {
            guard let data = try? Data(contentsOf: removedURL) else { return [:] }
            return (try? JSONDecoder.shelf.decode([String: ShelfBook].self, from: data)) ?? [:]
        }
        set {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? JSONEncoder.shelf.encode(newValue) { try? data.write(to: removedURL, options: .atomic) }
        }
    }

    // MARK: Files

    func folder(for id: String) -> URL {
        // Ids are OPDS ids ("urn:uuid:…"): keep folder names safe.
        let safe = id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? String($0) : "_" }.joined()
        return directory.appendingPathComponent(safe, isDirectory: true)
    }

    func fileURL(_ book: ShelfBook) -> URL { folder(for: book.id).appendingPathComponent(book.isEPUB ? "book.epub" : "book.pdf") }

    /// The unpacked EPUB, for the reader's web view (it may only read inside this folder).
    func contentFolder(_ book: ShelfBook) -> URL { folder(for: book.id).appendingPathComponent("content", isDirectory: true) }

    func coverURL(_ book: ShelfBook) -> URL? {
        let url = folder(for: book.id).appendingPathComponent("cover")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func epub(_ book: ShelfBook) throws -> EPUBBook {
        try EPUBBook.open(ZipArchive(try Data(contentsOf: fileURL(book))))
    }

    // MARK: Reading position

    /// Saves where you are; `chapters` is the spine length (EPUB) or page count (PDF). The last
    /// chapter scrolled to its end marks the book finished.
    func saveProgress(_ book: ShelfBook, chapter: Int, fraction: Double, chapters: Int, chapterTitle: String? = nil) {
        guard let i = books.firstIndex(where: { $0.id == book.id }), chapters > 0 else { return }
        let fraction = min(max(fraction, 0), 1)
        books[i].chapter = min(max(chapter, 0), chapters - 1)
        books[i].chapterFraction = fraction
        books[i].chapterTitle = chapterTitle
        books[i].progress = min((Double(books[i].chapter) + fraction) / Double(chapters), 1)
        books[i].lastReadAt = Date()
        if books[i].chapter == chapters - 1 && fraction >= 0.98 { books[i].finished = true }
        save()
    }

    func setFinished(_ book: ShelfBook, _ finished: Bool) {
        guard let i = books.firstIndex(where: { $0.id == book.id }) else { return }
        books[i].finished = finished
        if !finished && books[i].progress >= 0.99 {
            books[i].chapter = 0
            books[i].chapterFraction = 0
            books[i].progress = 0
        }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder.shelf.encode(books) { try? data.write(to: listURL, options: .atomic) }
    }
}

private extension JSONEncoder {
    static let shelf: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

private extension JSONDecoder {
    static let shelf: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
