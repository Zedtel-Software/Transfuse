import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// An EPUB 2 or 3 book: metadata, the reading order (spine) and the table of contents. Paths
/// are inside the archive, ready to extract and load in a web view.
struct EPUBBook: Hashable, Sendable {
    struct Chapter: Hashable, Sendable {
        /// Archive path of the XHTML file.
        var path: String
        /// From the table of contents, when it names this file.
        var title: String?
    }

    struct TOCItem: Hashable, Sendable {
        var title: String
        /// Archive path, plus "#fragment" when the entry points inside a file.
        var target: String
        var level: Int
        /// A section heading without its own link (it opens its first entry).
        var isHeading = false

        var path: String { String(target.split(separator: "#", maxSplits: 1).first ?? "") }
    }

    var title: String
    var author: String
    var language: String?
    var chapters: [Chapter]
    var toc: [TOCItem]
    var coverPath: String?

    enum Failure: LocalizedError, Equatable {
        case notAnEPUB(String)
        var errorDescription: String? {
            switch self {
            case .notAnEPUB(let why): "This isn't a readable EPUB (\(why))."
            }
        }
    }

    /// Index of the spine chapter that holds `path` (TOC targets, internal links).
    func chapterIndex(for path: String) -> Int? {
        let file = String(path.split(separator: "#", maxSplits: 1).first ?? "")
        return chapters.firstIndex { $0.path == file }
    }

    static func open(_ archive: ZipArchive) throws -> EPUBBook {
        let container = try XMLTree.parse(archive.contents(of: "META-INF/container.xml"))
        guard let opfPath = container.first("rootfile")?.attributes["full-path"] else { throw Failure.notAnEPUB("no package file") }
        let opf = try XMLTree.parse(archive.contents(of: opfPath))
        let base = (opfPath as NSString).deletingLastPathComponent

        struct Item { var href: String; var type: String; var properties: String }
        var manifest: [String: Item] = [:]
        for item in opf.all("item") {
            guard let id = item.attributes["id"], let href = item.attributes["href"] else { continue }
            manifest[id] = Item(href: resolve(href, against: base), type: item.attributes["media-type"] ?? "",
                                properties: item.attributes["properties"] ?? "")
        }
        let spine = opf.first("spine")
        var chapters: [Chapter] = []
        for ref in opf.all("itemref") {
            guard ref.attributes["linear"] != "no", let id = ref.attributes["idref"], let item = manifest[id] else { continue }
            chapters.append(Chapter(path: item.href))
        }
        guard !chapters.isEmpty else { throw Failure.notAnEPUB("an empty reading order") }

        // Table of contents: the EPUB 3 nav document, else the EPUB 2 NCX.
        var toc: [TOCItem] = []
        if let nav = manifest.values.first(where: { $0.properties.split(separator: " ").contains("nav") }),
           let tree = try? XMLTree.parse(archive.contents(of: nav.href)) {
            toc = navTOC(tree, base: (nav.href as NSString).deletingLastPathComponent)
        }
        if toc.isEmpty, let ncxID = spine?.attributes["toc"] ?? manifest.first(where: { $0.value.type == "application/x-dtbncx+xml" })?.key,
           let ncx = manifest[ncxID], let tree = try? XMLTree.parse(archive.contents(of: ncx.href)) {
            toc = ncxTOC(tree, base: (ncx.href as NSString).deletingLastPathComponent)
        }
        for item in toc where !item.isHeading {
            if let i = chapters.firstIndex(where: { $0.path == item.path }), chapters[i].title == nil { chapters[i].title = item.title }
        }

        // Cover: EPUB 3 cover-image, else EPUB 2 <meta name="cover">.
        let coverID = opf.all("meta").first { $0.attributes["name"] == "cover" }?.attributes["content"]
        let cover = manifest.values.first { $0.properties.split(separator: " ").contains("cover-image") }?.href
            ?? coverID.flatMap { manifest[$0]?.href }

        let title = opf.first("title")?.text ?? (opfPath as NSString).lastPathComponent
        let authors = opf.all("creator").map(\.text).filter { !$0.isEmpty }
        return EPUBBook(title: title, author: authors.joined(separator: ", "), language: opf.first("language")?.text,
                        chapters: chapters, toc: toc, coverPath: cover)
    }

    /// "../Text/ch1.xhtml" against "OEBPS/Nav" → "OEBPS/Text/ch1.xhtml" (percent-decoded).
    static func resolve(_ href: String, against base: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        let (file, fragment) = decoded.split(separator: "#", maxSplits: 1).map(String.init).splitFirst
        var parts = base.isEmpty || file.hasPrefix("/") ? [] : base.split(separator: "/").map(String.init)
        for part in file.split(separator: "/").map(String.init) {
            switch part {
            case ".", "": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        let path = parts.joined(separator: "/")
        return fragment.map { "\(path)#\($0)" } ?? path
    }

    private static func navTOC(_ tree: XMLTree.Node, base: String) -> [TOCItem] {
        // The <nav> whose epub:type is "toc" (else the first nav).
        let navs = tree.all("nav")
        guard let nav = navs.first(where: { $0.attributes["type"]?.contains("toc") == true || $0.attributes["epub:type"]?.contains("toc") == true })
                ?? navs.first, let list = nav.children.first(where: { $0.name == "ol" }) else { return [] }
        var items: [TOCItem] = []
        func walk(_ ol: XMLTree.Node, level: Int) {
            for li in ol.children where li.name == "li" {
                if let a = li.children.first(where: { $0.name == "a" }), let href = a.attributes["href"] {
                    items.append(TOCItem(title: a.text, target: resolve(href, against: base), level: level))
                } else if let span = li.children.first(where: { $0.name == "span" }) {
                    // A heading without a link: use its first child's target.
                    if let first = li.first("a"), let href = first.attributes["href"] {
                        items.append(TOCItem(title: span.text, target: resolve(href, against: base), level: level, isHeading: true))
                    }
                }
                if let sub = li.children.first(where: { $0.name == "ol" }) { walk(sub, level: level + 1) }
            }
        }
        walk(list, level: 0)
        return items
    }

    private static func ncxTOC(_ tree: XMLTree.Node, base: String) -> [TOCItem] {
        guard let map = tree.first("navMap") else { return [] }
        var items: [TOCItem] = []
        func walk(_ node: XMLTree.Node, level: Int) {
            for point in node.children where point.name == "navPoint" {
                if let src = point.first("content")?.attributes["src"] {
                    let title = point.first("navLabel")?.first("text")?.text ?? ""
                    items.append(TOCItem(title: title, target: resolve(src, against: base), level: level))
                }
                walk(point, level: level + 1)
            }
        }
        walk(map, level: 0)
        return items
    }
}

private extension Array where Element == String {
    var splitFirst: (String, String?) { (first ?? "", count > 1 ? self[1] : nil) }
}

/// A small XML tree (element names without prefixes, text gathered per element).
enum XMLTree {
    final class Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        var ownText = ""

        init(name: String, attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }

        /// All text inside, whitespace collapsed.
        var text: String {
            (ownText + children.map(\.text).joined(separator: " "))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        func first(_ name: String) -> Node? {
            for child in children {
                if child.name == name { return child }
                if let found = child.first(name) { return found }
            }
            return nil
        }

        func all(_ name: String) -> [Node] {
            children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) }
        }
    }

    static func parse(_ bytes: [UInt8]) throws -> Node {
        let delegate = Builder()
        let parser = XMLParser(data: Data(bytes))
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), let root = delegate.root else { throw EPUBBook.Failure.notAnEPUB("unreadable XML") }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: Node?
        var stack: [Node] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            // Keep "epub:type" findable as "type" too (namespaced attributes keep their prefix).
            var attrs = attributes
            for (key, value) in attributes where key.contains(":") {
                attrs[String(key.split(separator: ":").last!)] = attrs[String(key.split(separator: ":").last!)] ?? value
            }
            let node = Node(name: name, attributes: attrs)
            if let parent = stack.last { parent.children.append(node) } else { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.ownText += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            stack.removeLast()
        }
    }
}
