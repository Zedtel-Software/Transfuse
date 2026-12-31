import PDFKit
import MediaPlayer
import SwiftUI
import UIKit
import WebKit

/// Reads a book from the shelf: EPUB chapter by chapter in a web view (the book's own XHTML
/// and styles, with the reader's page, serif and column on top), PDF in PDFKit. Remembers
/// where you are as you go.
struct ShelfReaderView: View {
    var book: ShelfBook

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("ReaderTextScale") private var textScale = 1.0

    @State private var epub: EPUBBook?
    @State private var pdfPages = 0
    @State private var location = ReaderLocation()
    /// How far into the current chapter, as the reader scrolls (not a jump target).
    @State private var fraction = 0.0
    @State private var failure: String?
    @State private var showsContents = false
    @State private var showsVolume = false
    @State private var aside: Aside?
    /// Chosen in Contents, and shown once that has closed.
    @State private var fromContents: Aside?

    /// A page outside the reading order.
    private struct Aside: Identifiable {
        var path: String
        var fragment: String?
        var id: String { path + "#" + (fragment ?? "") }
    }

    /// Radio steps through your stations; anything else through its queue.
    private func step(_ direction: Int) {
        if let station = model.audio.currentRadio {
            let all = model.radio.stations
            guard let i = all.firstIndex(where: { $0.id == station.id }), all.count > 1 else { return }
            model.playRadio(all[(i + direction + all.count) % all.count])
        } else if direction > 0 {
            model.audio.next()
        } else {
            model.audio.previous()
        }
    }

    init(book: ShelfBook) {
        self.book = book
        _location = State(initialValue: ReaderLocation(chapter: book.chapter, fraction: book.chapterFraction))
        _fraction = State(initialValue: book.chapterFraction)
    }

    private var shelf: BookShelf { model.shelf }
    private var current: ShelfBook { shelf.book(book.id) ?? book }

    var body: some View {
        NavigationStack {
            reader
                .background(Palette.readerPage.ignoresSafeArea())
                .safeAreaInset(edge: .bottom) { footer }
                .toolbar { readerToolbar }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Palette.readerPage, for: .navigationBar)
                .sheet(isPresented: $showsContents, onDismiss: {
                    aside = fromContents
                    fromContents = nil
                }) { contents }
                .sheet(item: $aside) { asidePage($0) }
        }
        .task { await open() }
    }

    @ViewBuilder private var reader: some View {
        if let failure {
            ContentUnavailableView("Couldn't Open the Book", systemImage: "book.closed", description: Text(failure))
        } else if book.isEPUB {
            if let epub {
                EPUBChapterView(folder: shelf.contentFolder(book), chapters: epub.chapters.map(\.path), path: epub.chapters[location.chapter].path, location: location,
                                textScale: textScale) { value in
                    fraction = value
                    save()
                } onChapter: { index, fragment in
                    go(to: index, fragment: fragment)
                } onExternal: { url in
                    openURL(url)
                } onAside: { path, fragment in
                    aside = Aside(path: path, fragment: fragment)
                }
                .ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            PDFReaderView(url: shelf.fileURL(book), location: location) { page, count in
                pdfPages = count
                location.chapter = page
                // A page on screen counts as read, so the last page finishes the book.
                fraction = 1
                save()
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder private func asidePage(_ page: Aside) -> some View {
        NavigationStack {
            if let epub {
                EPUBChapterView(folder: shelf.contentFolder(book), chapters: epub.chapters.map(\.path), path: page.path,
                                location: ReaderLocation(fragment: page.fragment), textScale: textScale) { _ in
                } onChapter: { index, fragment in
                    aside = nil
                    go(to: index, fragment: fragment)
                } onExternal: { url in
                    openURL(url)
                } onAside: { path, fragment in
                    aside = Aside(path: path, fragment: fragment)
                }
                .id(page.id)
                .ignoresSafeArea(edges: .bottom)
                .background(Palette.readerPage.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { CloseToolbar { aside = nil } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ToolbarContentBuilder private var readerToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Label("Library", systemImage: "chevron.left") }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 1) {
                Text(current.title).font(.zed(15, .semibold)).lineLimit(1)
                if let subtitle = chapterTitle ?? (book.isEPUB ? nil : "Page \(location.chapter + 1) of \(max(pdfPages, 1))") {
                    Text(subtitle).font(.zed(12)).lineLimit(1).foregroundStyle(Palette.textTertiary)
                }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if model.audio.current != nil {
                Button { step(-1) } label: { Image(systemName: "backward.fill") }
                    .accessibilityLabel("Previous")
                Button { model.audio.toggle() } label: { Image(systemName: model.audio.isPlaying ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(model.audio.isPlaying ? "Pause" : "Play")
                Button { step(1) } label: { Image(systemName: "forward.fill") }
                    .accessibilityLabel("Next")
                Button { showsVolume = true } label: { Image(systemName: "speaker.wave.2.fill") }
                    .accessibilityLabel("Volume")
                    .popover(isPresented: $showsVolume) {
                        ReaderVolume().frame(width: 260, height: 34).padding(18).presentationCompactAdaptation(.popover)
                    }
            }
            Menu {
                if book.isEPUB {
                    Section("Text Size") {
                        Button("Larger Text", systemImage: "textformat.size.larger") { textScale = min(textScale + 0.1, 1.8) }
                            .disabled(textScale >= 1.8)
                        Button("Smaller Text", systemImage: "textformat.size.smaller") { textScale = max(textScale - 0.1, 0.7) }
                            .disabled(textScale <= 0.7)
                        if abs(textScale - 1) > 0.01 { Button("Default Size") { textScale = 1 } }
                    }
                }
                Button(current.finished ? "Mark as Unread" : "Mark as Finished", systemImage: current.finished ? "arrow.uturn.backward" : "checkmark") {
                    shelf.setFinished(current, !current.finished)
                }
            } label: { Image(systemName: "textformat.size") }
                .accessibilityLabel("Reading options")
            if book.isEPUB, let epub, !epub.toc.isEmpty {
                Button { showsContents = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Contents")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 18) {
            if book.isEPUB, let epub {
                Button { go(to: location.chapter - 1, fraction: 1) } label: { Image(systemName: "chevron.left") }
                    .disabled(location.chapter == 0)
                    .accessibilityLabel("Previous chapter")
                Text("\(Int(progress * 100))%").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                ProgressTrack(value: progress, height: 3, tint: Palette.reading).frame(maxWidth: 600)
                Text("\(location.chapter + 1) of \(epub.chapters.count)").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                Button { go(to: location.chapter + 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(location.chapter + 1 >= epub.chapters.count)
                    .accessibilityLabel("Next chapter")
            } else if pdfPages > 0 {
                Text("\(Int(progress * 100))%").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textTertiary)
                ProgressTrack(value: progress, height: 3, tint: Palette.reading).frame(maxWidth: 600)
                Text("Page \(location.chapter + 1) of \(pdfPages)").font(.zed(13)).monospacedDigit().foregroundStyle(Palette.textTertiary)
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .tint(Palette.reading)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 24)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(Palette.readerPage)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private var contents: some View {
        NavigationStack {
            List {
                if let epub {
                    ForEach(Array(epub.toc.enumerated()), id: \.offset) { _, item in
                        Button {
                            showsContents = false
                            if epub.chapterIndex(for: item.path) == nil {
                                let parts = item.target.split(separator: "#", maxSplits: 1).map(String.init)
                                if let path = parts.first { fromContents = Aside(path: path, fragment: parts.count > 1 ? parts[1] : nil) }
                            }
                            if let index = epub.chapterIndex(for: item.path) {
                                let fragment = item.target.split(separator: "#", maxSplits: 1).dropFirst().first.map(String.init)
                                go(to: index, fragment: fragment)
                            }
                        } label: {
                            HStack {
                                Text(item.title)
                                    .font(item.isHeading ? Font.zed(13, .semibold) : Font.zed(15, epub.chapterIndex(for: item.path) == location.chapter ? .semibold : .regular))
                                    .foregroundStyle(item.isHeading ? Palette.textTertiary : Palette.textPrimary)
                                    .textCase(item.isHeading ? .uppercase : nil)
                                Spacer()
                                if !item.isHeading, epub.chapterIndex(for: item.path) == location.chapter {
                                    Image(systemName: "bookmark.fill").foregroundStyle(Palette.reading).accessibilityLabel("Current chapter")
                                }
                            }
                            .padding(.leading, CGFloat(item.level) * 16)
                        }
                    }
                }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { showsContents = false } }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Position

    private var chapterCount: Int { book.isEPUB ? (epub?.chapters.count ?? 0) : pdfPages }

    private var progress: Double {
        guard chapterCount > 0 else { return current.progress }
        return min((Double(location.chapter) + fraction) / Double(chapterCount), 1)
    }

    /// The chapter's own TOC title, else the nearest one before it.
    private var chapterTitle: String? {
        guard let epub else { return nil }
        return epub.chapters[...min(location.chapter, epub.chapters.count - 1)].reversed().lazy.compactMap(\.title).first
    }

    private func open() async {
        guard book.isEPUB else { return }
        let saved = current
        let file = shelf.fileURL(book)
        do {
            let parsed = try await Task.detached { try EPUBBook.open(ZipArchive(Data(contentsOf: file))) }.value
            location = ReaderLocation(chapter: min(saved.chapter, parsed.chapters.count - 1), fraction: saved.chapterFraction)
            fraction = location.fraction
            epub = parsed
        } catch {
            failure = error.localizedDescription
        }
    }

    private func go(to chapter: Int, fragment: String? = nil, fraction start: Double = 0) {
        guard chapter >= 0, chapter < chapterCount else { return }
        location = ReaderLocation(chapter: chapter, fragment: fragment, fraction: start, jump: location.jump + 1)
        fraction = start
        save()
    }

    private func save() {
        guard chapterCount > 0 else { return }
        shelf.saveProgress(current, chapter: location.chapter, fraction: fraction, chapters: chapterCount, chapterTitle: chapterTitle)
    }
}

/// Where the reader should be: a chapter (or PDF page), and an anchor or scroll fraction in
/// it. `jump` makes going to the same place again count as a new jump.
struct ReaderLocation: Equatable {
    var chapter = 0
    var fragment: String? = nil
    var fraction = 0.0
    var jump = 0
}

/// One EPUB chapter in a web view, read straight from the unpacked book. Reports the scroll
/// fraction; links to other chapters come back as chapter jumps, web links open outside.
struct EPUBChapterView: UIViewRepresentable {
    var folder: URL
    /// The spine, as archive paths (to map links to chapters).
    var chapters: [String]
    var path: String
    var location: ReaderLocation
    var textScale: Double
    var onScroll: (Double) -> Void
    var onChapter: (Int, String?) -> Void
    var onExternal: (URL) -> Void
    var onAside: (String, String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.readerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.add(context.coordinator, name: "reader")
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.dataDetectorTypes = []
        // A book's own scripts don't run; the reader's script still does.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = UIColor(Palette.readerPage)
        web.scrollView.backgroundColor = UIColor(Palette.readerPage)
        web.scrollView.contentInsetAdjustmentBehavior = .always
        web.allowsLinkPreview = false
        web.scrollView.delegate = context.coordinator
        context.coordinator.blockNetwork(web)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        if abs(web.pageZoom - textScale) > 0.001 {
            web.pageZoom = textScale
            context.coordinator.restore(web, fraction: context.coordinator.lastFraction)
        }
        context.coordinator.load(web)
    }

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "reader")
    }

    /// Reader page on top of the book's styles (light and dark), a phone-width viewport, and
    /// scroll reports to the app.
    static let readerScript = """
    (function () {
      var ns = 'http://www.w3.org/1999/xhtml';
      var head = document.head || document.documentElement;
      if (!document.querySelector('meta[name=viewport]')) {
        var meta = document.createElementNS(ns, 'meta');
        meta.setAttribute('name', 'viewport');
        meta.setAttribute('content', 'width=device-width, initial-scale=1');
        head.appendChild(meta);
      }
      var style = document.createElementNS(ns, 'style');
      style.textContent = [
        ':root { color-scheme: light dark; -webkit-text-size-adjust: 100%; }',
        'html, body { background: #FDF7E8 !important; color: #33473F !important; }',
        'body { max-width: 40em; margin: 0 auto !important; padding: 1.6em 1.4em 3em !important;',
        '  font-family: ui-serif, Georgia, serif; font-size: 1.15rem; line-height: 1.6; overflow-wrap: break-word; }',
        'img, svg, video { max-width: 100% !important; height: auto !important; }',
        'a { color: #C98A12; }',
        'pre, code { white-space: pre-wrap; }',
        '@media (prefers-color-scheme: dark) {',
        '  html, body { background: #14110D !important; color: rgba(245, 240, 232, 0.9) !important; }',
        '  a { color: #E0A636; }',
        '}'
      ].join('\\n');
      head.appendChild(style);
      window.transfuseReport = function () {
        var max = document.documentElement.scrollHeight - window.innerHeight;
        window.webkit.messageHandlers.reader.postMessage(max > 4 ? Math.min(Math.max(window.scrollY / max, 0), 1) : 1);
      };
      var timer;
      window.addEventListener('scroll', function () {
        clearTimeout(timer);
        timer = setTimeout(window.transfuseReport, 250);
      }, { passive: true });
    })();
    """

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, UIScrollViewDelegate {
        var parent: EPUBChapterView
        private var loaded: (path: String, location: ReaderLocation)?
        var lastFraction = 0.0

        /// Set once the block on network loads is in place; no chapter is shown before that.
        private var offline = false

        init(_ parent: EPUBChapterView) { self.parent = parent }

        /// A book is read from what's in it: pictures, styles and frames from the web aren't fetched.
        func blockNetwork(_ web: WKWebView) {
            let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]"#
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "reader-offline", encodedContentRuleList: rules) { [weak self, weak web] list, _ in
                MainActor.assumeIsolated {
                    guard let self, let web, let list else { return }
                    web.configuration.userContentController.add(list)
                    self.offline = true
                    self.load(web)
                }
            }
        }

        private var fileURL: URL { parent.folder.appendingPathComponent(parent.path) }

        func load(_ web: WKWebView) {
            guard offline else { return }
            if let loaded, loaded.path == parent.path, loaded.location == parent.location { return }
            loaded = (parent.path, parent.location)
            lastFraction = parent.location.fraction
            web.loadFileURL(fileURL, allowingReadAccessTo: parent.folder)
        }

        /// Scrolls to the jump's anchor or fraction once the chapter has laid out.
        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            guard let target = loaded?.location else { return }
            if let fragment = target.fragment, let id = try? String(data: JSONEncoder().encode(fragment), encoding: .utf8) {
                web.evaluateJavaScript("var e = document.getElementById(\(id)); if (e) { e.scrollIntoView(); } transfuseReport();")
            } else {
                restore(web, fraction: target.fraction)
            }
        }

        func restore(_ web: WKWebView, fraction: Double) {
            web.evaluateJavaScript("""
            window.scrollTo(0, \(fraction) * Math.max(0, document.documentElement.scrollHeight - window.innerHeight)); transfuseReport();
            """)
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            // Anything but a tapped link may only show the book itself (no redirects to the web).
            guard action.navigationType == .linkActivated else {
                return decisionHandler(url.isFileURL || url.scheme == "about" || url.scheme == "data" ? .allow : .cancel)
            }
            if url.isFileURL {
                let root = parent.folder.standardizedFileURL.path + "/"
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(root) else { return decisionHandler(.cancel) }
                let archivePath = String(path.dropFirst(root.count))
                if archivePath == parent.path {
                    decisionHandler(.allow) // an anchor in this chapter
                } else {
                    decisionHandler(.cancel)
                    if let index = parent.chapters.firstIndex(of: archivePath) {
                        parent.onChapter(index, url.fragment)
                    } else if FileManager.default.fileExists(atPath: path) {
                        // Not in the reading order: footnotes and the like.
                        parent.onAside(archivePath, url.fragment)
                    }
                }
            } else {
                decisionHandler(.cancel)
                if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { parent.onExternal(url) }
            }
        }

        // Reported from here too, so your place is kept whatever the page's script does.
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { report(scrollView) }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { report(scrollView) }
        }

        private func report(_ scrollView: UIScrollView) {
            (scrollView.superview as? WKWebView)?.evaluateJavaScript("window.transfuseReport && transfuseReport();")
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = (message.body as? NSNumber)?.doubleValue else { return }
            lastFraction = value
            parent.onScroll(value)
        }
    }
}

/// A PDF in PDFKit, opened at the saved page; reports each page that comes on screen.
struct PDFReaderView: UIViewRepresentable {
    var url: URL
    var location: ReaderLocation
    var onPage: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(Palette.readerPage)
        view.document = PDFDocument(url: url)
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.go(view)
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: PDFReaderView
        private var shown: ReaderLocation?

        init(_ parent: PDFReaderView) { self.parent = parent }

        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: view)
        }

        func go(_ view: PDFView) {
            guard shown != parent.location, let document = view.document, document.pageCount > 0 else { return }
            shown = parent.location
            if let page = document.page(at: min(parent.location.chapter, document.pageCount - 1)), page != view.currentPage {
                view.go(to: page)
            }
        }

        @objc private func pageChanged(_ note: Notification) {
            guard shown != nil, let view = note.object as? PDFView, let document = view.document, let page = view.currentPage else { return }
            let index = document.index(for: page)
            // Keep jumps from re-firing when the page we report comes back as the location.
            shown?.chapter = index
            parent.onPage(index, document.pageCount)
        }
    }
}

/// The device volume slider.
private struct ReaderVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { MPVolumeView() }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}
