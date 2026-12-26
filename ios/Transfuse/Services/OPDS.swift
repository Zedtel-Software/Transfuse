import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An OPDS 1.x catalog page (Atom): Calibre's content server, and other book servers (COPS,
/// Kavita, Komga, calibre-web) that speak OPDS.
struct OPDSFeed: Hashable, Sendable {
    var title: String
    var entries: [OPDSEntry]
    /// Paging and navigation.
    var next: URL?
    var up: URL?
    var start: URL?
    /// "…/opds/search/{searchTerms}"; nil when the server offers no search template.
    var searchTemplate: String?
    /// An OpenSearch description to read the template from, when there's no direct one.
    var openSearchDescription: URL?

    /// A page of books (as opposed to a menu of sub-catalogs).
    var isAcquisition: Bool { entries.contains { !$0.acquisitions.isEmpty } }

    func searchURL(_ terms: String) -> URL? {
        guard let template = searchTemplate,
              let encoded = terms.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: template.replacingOccurrences(of: "{searchTerms}", with: encoded))
    }
}

struct OPDSEntry: Hashable, Identifiable, Sendable {
    var id: String
    var title: String
    var authors: [String] = []
    /// Description and metadata as plain text (Calibre puts tags and series here).
    var summary: String = ""
    var published: Date? = nil
    var categories: [String] = []
    /// A sub-catalog (navigation entries).
    var navigation: URL? = nil
    var acquisitions: [Acquisition] = []
    var cover: URL? = nil
    var thumbnail: URL? = nil

    struct Acquisition: Hashable, Sendable {
        var url: URL
        var type: String
        var length: Int64?

        /// "EPUB", "PDF", "MOBI"…
        var format: String {
            let known = ["application/epub+zip": "EPUB", "application/pdf": "PDF", "application/x-mobipocket-ebook": "MOBI",
                         "application/vnd.amazon.ebook": "AZW", "application/x-mobi8-ebook": "AZW3", "application/x-cbz": "CBZ",
                         "application/vnd.comicbook+zip": "CBZ", "text/plain": "TXT", "application/x-fictionbook+xml": "FB2"]
            if let name = known[type.lowercased()] { return name }
            let ext = url.pathExtension.uppercased()
            return ext.isEmpty ? (url.deletingLastPathComponent().lastPathComponent.uppercased()) : ext
        }
    }

    var author: String { authors.joined(separator: ", ") }

    /// The download the app can read: EPUB first, then PDF.
    var readable: Acquisition? {
        acquisitions.first { $0.format == "EPUB" } ?? acquisitions.first { $0.format == "PDF" }
    }
}

enum OPDSError: LocalizedError, Equatable {
    case notAFeed

    var errorDescription: String? { "That address doesn't serve an OPDS catalog. For Calibre, it's the content server's address (port 8080 by default)." }
}

enum OPDSParser {
    /// Parses an Atom catalog; links are resolved against `base` (the feed's URL).
    static func feed(_ data: Data, base: URL) throws -> OPDSFeed {
        let delegate = Delegate(base: base)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse(), delegate.sawFeed else { throw OPDSError.notAFeed }
        return delegate.feed
    }

    /// The Atom search template from an OpenSearch description document.
    static func openSearchTemplate(_ data: Data, base: URL) -> String? {
        final class Reader: NSObject, XMLParserDelegate {
            var template: String?
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                        attributes: [String: String] = [:]) {
                guard name == "Url", template == nil || attributes["type"]?.contains("atom") == true else { return }
                template = attributes["template"]
            }
        }
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        parser.parse()
        guard let template = reader.template else { return nil }
        return resolveTemplate(template, base: base)
    }

    /// Resolves a search template against `base` without percent-encoding its braces.
    static func resolveTemplate(_ template: String, base: URL) -> String? {
        let placeholder = template.replacingOccurrences(of: "{searchTerms}", with: "SEARCHTERMS")
        return URL(string: placeholder, relativeTo: base)?.absoluteString.replacingOccurrences(of: "SEARCHTERMS", with: "{searchTerms}")
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        let base: URL
        var feed = OPDSFeed(title: "", entries: [])
        var sawFeed = false

        private var entry: OPDSEntry?
        private var inAuthor = false
        private var contentDepth = 0
        private var text = ""
        private var contentText = ""

        init(base: URL) { self.base = base }

        private func url(_ href: String?) -> URL? {
            guard let href, !href.isEmpty else { return nil }
            // Search templates contain braces; everything else is a normal reference.
            return URL(string: href, relativeTo: base)?.absoluteURL
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if contentDepth > 0 {
                contentDepth += 1
                if name == "br" || name == "p" || name == "div" || name == "li" { contentText += "\n" }
                return
            }
            text = ""
            switch name {
            case "feed": sawFeed = true
            case "entry": entry = OPDSEntry(id: "", title: "")
            case "author": inAuthor = true
            case "content", "summary":
                if entry != nil {
                    contentDepth = 1
                    contentText = ""
                }
            case "category":
                if let label = attributes["label"] ?? attributes["term"], !label.isEmpty { entry?.categories.append(label) }
            case "link":
                link(attributes)
            default: break
            }
        }

        private func link(_ a: [String: String]) {
            let rel = a["rel"] ?? ""
            let type = (a["type"] ?? "").lowercased()
            if var e = entry {
                guard let href = url(a["href"]) else { return }
                if rel.hasPrefix("http://opds-spec.org/acquisition") {
                    e.acquisitions.append(.init(url: href, type: type, length: a["length"].flatMap { Int64($0) }))
                } else if rel == "http://opds-spec.org/image" || rel == "http://opds-spec.org/cover" {
                    e.cover = e.cover ?? href
                } else if rel == "http://opds-spec.org/image/thumbnail" || rel == "http://opds-spec.org/thumbnail" {
                    e.thumbnail = e.thumbnail ?? href
                } else if type.contains("atom+xml") && (rel.isEmpty || rel == "subsection" || rel.hasPrefix("http://opds-spec.org/sort")
                                                      || rel == "alternate" && type.contains("profile=opds-catalog")) {
                    e.navigation = e.navigation ?? href
                }
                entry = e
                return
            }
            switch rel {
            case "next": feed.next = url(a["href"])
            case "up": feed.up = url(a["href"])
            case "start": feed.start = url(a["href"])
            case "search":
                guard let href = a["href"] else { return }
                if href.contains("{searchTerms}") {
                    feed.searchTemplate = OPDSParser.resolveTemplate(href, base: base)
                } else if type.contains("opensearchdescription") {
                    feed.openSearchDescription = url(href)
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if contentDepth > 0 { contentText += string } else { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            let s = String(decoding: block, as: UTF8.self)
            if contentDepth > 0 { contentText += s } else { text += s }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if contentDepth > 0 {
                contentDepth -= 1
                if contentDepth == 0, entry != nil {
                    // Escaped HTML (type="html") arrives as text: strip it like podcast notes.
                    let plain = PodcastText.plain(contentText)
                    if entry!.summary.isEmpty { entry!.summary = plain }
                }
                return
            }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "entry":
                if var e = entry {
                    if e.id.isEmpty { e.id = (e.navigation ?? e.acquisitions.first?.url)?.absoluteString ?? e.title }
                    feed.entries.append(e)
                }
                entry = nil
            case "author": inAuthor = false
            case "name" where inAuthor && entry != nil:
                if !value.isEmpty { entry!.authors.append(value) }
            case "title":
                if entry != nil { entry!.title = value } else if feed.title.isEmpty { feed.title = value }
            case "id": entry?.id = value
            case "published", "issued", "date":
                if entry != nil, entry!.published == nil { entry!.published = OPDSParser.date(value) }
            default: break
            }
            text = ""
        }
    }

    static func date(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime], [.withFullDate]] {
            iso.formatOptions = options
            if let d = iso.date(from: s) { return d }
        }
        return PodcastText.date(s)
    }
}
