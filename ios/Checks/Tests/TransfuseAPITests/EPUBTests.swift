import Foundation
import XCTest
@testable import TransfuseAPI

final class EPUBTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "epub", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testInflateAndCRC() throws {
        XCTAssertEqual(CRC32.checksum(Array("123456789".utf8)), 0xCBF43926, "the CRC-32 check value")
        // Fixed-Huffman block for "hello hello hello" (from zlib, raw deflate).
        let raw: [UInt8] = [0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0xc8, 0x40, 0x90, 0x00]
        XCTAssertEqual(String(decoding: try Inflate.inflate(raw), as: UTF8.self), "hello hello hello")
        XCTAssertThrowsError(try Inflate.inflate([0xcb, 0x48]), "a truncated stream fails cleanly")
    }

    func testZipEntriesAndExtraction() throws {
        let zip = try ZipArchive(fixture("salt-road"))
        XCTAssertEqual(zip.entry("mimetype")?.method, 0)
        XCTAssertEqual(String(decoding: try zip.contents(of: "mimetype"), as: UTF8.self), "application/epub+zip")
        let long = try zip.contents(of: "OEBPS/Text/chapter2.xhtml")
        XCTAssertGreaterThan(long.count, 50_000, "a long chapter: dynamic Huffman blocks")
        XCTAssertTrue(String(decoding: long, as: UTF8.self).contains("<h2 id=\"ferry\">"))
        XCTAssertEqual(try zip.contents(of: "OEBPS/Images/cover.jpg").count, 30_000, "incompressible bytes: stored blocks")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try zip.extract(to: dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("OEBPS/Text/chapter 1.xhtml").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.deletingLastPathComponent().appendingPathComponent("escape.txt").path),
                       "entries can't write outside the book's folder")
        XCTAssertThrowsError(try ZipArchive(Data("not a zip".utf8)))
    }

    func testEPUB3WithNavTOC() throws {
        let book = try EPUBBook.open(ZipArchive(fixture("salt-road")))
        XCTAssertEqual(book.title, "The Salt Road")
        XCTAssertEqual(book.author, "Ivo Lund, Mara Vane")
        XCTAssertEqual(book.language, "en")
        XCTAssertEqual(book.coverPath, "OEBPS/Images/cover.jpg")
        XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/Text/chapter 1.xhtml", "OEBPS/Text/chapter2.xhtml", "OEBPS/Text/chapter3.xhtml"],
                       "spine order, percent-decoded, without the non-linear notes")
        XCTAssertEqual(book.chapters.map(\.title), ["The Cartographer", "The Old Route", "Salt"])
        XCTAssertEqual(book.toc.map(\.title), ["The Cartographer", "Part Two", "The Old Route", "The Ferry", "Salt"],
                       "the toc nav, not landmarks; whitespace collapsed")
        XCTAssertEqual(book.toc.map(\.level), [0, 0, 1, 1, 0])
        XCTAssertEqual(book.toc.map(\.isHeading), [false, true, false, false, false], "Part Two has no link of its own")
        XCTAssertEqual(book.toc[3].target, "OEBPS/Text/chapter2.xhtml#ferry")
        XCTAssertEqual(book.chapterIndex(for: book.toc[3].target), 1)
    }

    func testCalibreEPUBWithNCX() throws {
        let book = try EPUBBook.open(ZipArchive(fixture("calibre-slow-tides")))
        XCTAssertEqual(book.title, "The Slow Tides")
        XCTAssertEqual(book.author, "Marah Vane")
        XCTAssertEqual(book.chapters.count, 1)
        XCTAssertFalse(book.toc.isEmpty, "the NCX table of contents")
        let html = String(decoding: try ZipArchive(fixture("calibre-slow-tides")).contents(of: book.chapters[0].path), as: UTF8.self)
        XCTAssertTrue(html.contains("lighthouse"))
    }

    func testPathResolution() {
        XCTAssertEqual(EPUBBook.resolve("../Text/ch%201.xhtml#p2", against: "OEBPS/Nav"), "OEBPS/Text/ch 1.xhtml#p2")
        XCTAssertEqual(EPUBBook.resolve("ch.xhtml", against: ""), "ch.xhtml")
        XCTAssertEqual(EPUBBook.resolve("./a/../b.xhtml", against: "OPS"), "OPS/b.xhtml")
    }
}

@MainActor
final class BookShelfTests: XCTestCase {
    private func copyFixture(_ name: String) throws -> URL {
        let source = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "epub", subdirectory: "Fixtures"))
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    func testAddReadAndRelaunch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = BookShelf(directory: dir)
        let book = try shelf.add(file: try copyFixture("salt-road"), id: "urn:uuid:salt", title: nil, author: nil, format: "EPUB", source: "calibre Library")
        XCTAssertEqual(book.title, "The Salt Road", "named from the EPUB when the catalog gives none")
        XCTAssertEqual(book.author, "Ivo Lund, Mara Vane")
        XCTAssertFalse(shelf.folder(for: book.id).lastPathComponent.contains(":"), "safe folder names")
        XCTAssertTrue(FileManager.default.fileExists(atPath: shelf.contentFolder(book).appendingPathComponent("OEBPS/Text/chapter2.xhtml").path))
        XCTAssertNotNil(shelf.coverURL(book), "the EPUB's cover image")
        XCTAssertEqual(try shelf.epub(book).chapters.count, 3)
        XCTAssertTrue(shelf.reading.isEmpty, "not started yet")

        shelf.saveProgress(book, chapter: 1, fraction: 0.5, chapters: 3, chapterTitle: "The Old Route")
        var saved = try XCTUnwrap(shelf.book(book.id))
        XCTAssertEqual(saved.progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(shelf.reading.map(\.id), [book.id])
        shelf.saveProgress(book, chapter: 2, fraction: 1, chapters: 3)
        saved = try XCTUnwrap(shelf.book(book.id))
        XCTAssertTrue(saved.finished, "the end of the last chapter")
        XCTAssertEqual(shelf.finished.map(\.id), [book.id])
        XCTAssertTrue(shelf.reading.isEmpty)

        let relaunched = BookShelf(directory: dir)
        XCTAssertEqual(relaunched.books.first?.chapter, 2)
        XCTAssertEqual(relaunched.books.first?.finished, true)
        relaunched.setFinished(saved, false)
        XCTAssertEqual(relaunched.book(book.id)?.progress, 0, "reading again starts over")

        relaunched.delete(saved)
        XCTAssertTrue(relaunched.books.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: relaunched.folder(for: book.id).path))
    }

    func testBrokenBooksAreRejected() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let shelf = BookShelf(directory: dir)
        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try Data("not a book".utf8).write(to: junk)
        XCTAssertThrowsError(try shelf.add(file: junk, id: "x", title: "X", author: nil, format: "EPUB", source: nil))
        XCTAssertTrue(shelf.books.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shelf.folder(for: "x").path), "nothing left behind")
    }
}

extension BookShelfTests {
    func testRemovingKeepsYourPlace() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try XCTUnwrap(Bundle.module.url(forResource: "salt-road", withExtension: "epub", subdirectory: "Fixtures"))
        func add(_ shelf: BookShelf) throws -> ShelfBook {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
            try FileManager.default.copyItem(at: source, to: copy)
            return try shelf.add(file: copy, id: "salt", title: nil, author: nil, format: "EPUB", source: nil)
        }
        let shelf = BookShelf(directory: dir)
        let book = try add(shelf)
        shelf.saveProgress(book, chapter: 1, fraction: 0.5, chapters: 3)
        shelf.delete(book)
        XCTAssertNil(shelf.book("salt"))
        let again = try add(BookShelf(directory: dir))
        XCTAssertEqual(again.chapter, 1)
        XCTAssertEqual(again.chapterFraction, 0.5, accuracy: 0.001)
    }
}
