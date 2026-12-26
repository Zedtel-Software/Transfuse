import SwiftUI

/// Book reader (design 2a iPad Books — Reader): glass toolbar, serif column, progress footer.
struct ReaderView: View {
    var book: Book

    @Environment(\.dismiss) private var dismiss
    @State private var fontScale: CGFloat = 1

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow(text: "Chapter Seven").padding(.bottom, 26)
                    Text("The Frozen Sound")
                        .font(.system(size: 34 * fontScale, weight: .semibold, design: .serif))
                        .tracking(-0.5)
                        .foregroundStyle(Palette.readerText)
                        .padding(.bottom, 34)
                    ForEach(MockData.readerParagraphs, id: \.self) { paragraph in
                        Text(paragraph)
                            .font(.system(size: 21 * fontScale, design: .serif))
                            .lineSpacing(21 * fontScale * 0.5)
                            .foregroundStyle(Palette.readerText)
                            .padding(.bottom, 22)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.readerPage.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { footer }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Label("Library", systemImage: "chevron.left") }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(book.title).font(.zed(15, .semibold))
                        Text(book.chapter.isEmpty ? "Chapter 1" : book.chapter).font(.zed(12)).foregroundStyle(Palette.textTertiary)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button("Larger Text") { fontScale = min(fontScale + 0.1, 1.6) }
                        Button("Smaller Text") { fontScale = max(fontScale - 0.1, 0.7) }
                    } label: { Image(systemName: "textformat.size") }
                        .accessibilityLabel("Text size")
                    Button {} label: { Image(systemName: "bookmark") }.accessibilityLabel("Bookmark")
                    Button {} label: { Image(systemName: "list.bullet") }.accessibilityLabel("Contents")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var footer: some View {
        HStack(spacing: 24) {
            Text("\(Int(book.progress * 100))% · Page 214 of 380").font(.zed(13)).foregroundStyle(Palette.textTertiary)
            ProgressTrack(value: book.progress, height: 3, tint: Palette.reading).frame(maxWidth: 600)
            Text("18 min left in chapter").font(.zed(13)).foregroundStyle(Palette.textTertiary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 24)
        .frame(height: 56)
        .background(Palette.readerPage)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

#Preview {
    ReaderView(book: MockData.books[0])
}
