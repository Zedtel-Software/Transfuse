import SwiftUI
import UniformTypeIdentifiers

/// Subtitles the player draws itself (from OpenSubtitles or a file), over any stream.
struct ExternalSubtitles: Equatable {
    var label: String
    var cues: [SubtitleCue]
    /// Seconds to shift them by (positive = later), for files timed to another release.
    var offset: TimeInterval = 0

    func text(at time: TimeInterval) -> String? { SubtitleFile.cue(at: time, in: cues, offset: offset)?.text }
}

extension ExternalSubtitles {
    /// A subtitle file saved with a download.
    init?(_ saved: SavedSubtitle) {
        guard let data = try? Data(contentsOf: saved.file) else { return nil }
        let cues = SubtitleFile.parse(data)
        guard !cues.isEmpty else { return nil }
        self.init(label: saved.label, cues: cues)
    }
}

/// The on-screen caption for external subtitles.
struct ExternalSubtitleOverlay: View {
    var text: String?

    var body: some View {
        if let text {
            Text(text)
                .font(.system(size: 19, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.9), radius: 2)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// In Audio & Subtitles: search OpenSubtitles for what's playing, load a file, fix timing.
struct ExternalSubtitlesSection: View {
    var title: String
    var identity: MediaIdentity?
    @Binding var external: ExternalSubtitles?

    @Environment(AppModel.self) private var model
    @State private var results: [SubtitleResult] = []
    @State private var searching = false
    @State private var searched = false
    @State private var loading: String?
    @State private var failure: String?
    @State private var importing = false

    private var subtitles: OpenSubtitlesConnection { model.openSubtitles }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let external {
                Eyebrow(text: "Showing", size: 10.5).padding(.top, 14).padding(.bottom, 4)
                OptionRow(title: external.label, subtitle: "\(external.cues.count) lines", selected: true) {
                    IconTile(systemImage: "captions.bubble.fill", tint: Palette.success, size: 34)
                } trailing: {
                    Button("Off") { self.external = nil }.buttonStyle(.glass).font(.zed(12.5, .semibold))
                }
                Stepper(value: Binding { external.offset } set: { self.external?.offset = $0 }, in: -30...30, step: 0.5) {
                    Text("Timing \(external.offset >= 0 ? "+" : "")\(external.offset, specifier: "%.1f") s")
                        .font(.zed(14)).foregroundStyle(Palette.textPrimary)
                }
                .padding(.vertical, 4)
            }

            HStack {
                Eyebrow(text: "From OpenSubtitles", size: 10.5)
                Spacer()
                if searching { ProgressView().controlSize(.small) }
                else if let left = subtitles.remaining { Text("\(left) downloads left today").font(.zed(11, .semibold)).foregroundStyle(Palette.textTertiary) }
            }
            .padding(.top, 14).padding(.bottom, 4)

            if !subtitles.isAvailable {
                Text("Add an OpenSubtitles API key in Settings › Sources › API Keys to search for subtitles.")
                    .font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 6)
            } else if searched && results.isEmpty && failure == nil {
                Text("No subtitles found in \(languageList).").font(.zed(13)).foregroundStyle(Palette.textTertiary).padding(.vertical, 6)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.zed(13)).foregroundStyle(Palette.live).padding(.vertical, 4)
            }
            ForEach(results.prefix(15)) { result in
                OptionRow(title: "\(result.languageName) · \(result.release)",
                          subtitle: detail(result), selected: external?.label == label(result)) {
                    IconTile(systemImage: result.isMachineMade ? "cpu" : "arrow.down.to.line",
                             tint: result.attributes.fromTrusted == true ? Palette.success : Palette.textSecondary, size: 34)
                } trailing: {
                    if loading == result.id {
                        ProgressView()
                    } else {
                        Button("Use") { use(result) }.buttonStyle(.glass).font(.zed(12.5, .semibold)).disabled(loading != nil)
                    }
                }
            }

            HStack(spacing: 13) {
                IconTile(systemImage: "square.and.arrow.up", tint: Palette.textPrimary, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("From a File").font(.zed(14.5, .semibold)).foregroundStyle(Palette.textPrimary)
                    Text(".srt · .vtt").font(.zCaption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Button("Choose File") { importing = true }.buttonStyle(.glassProminent).font(.zed(13, .semibold))
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.stroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .padding(.top, 14)
        }
        .task { await search() }
        .fileImporter(isPresented: $importing, allowedContentTypes: ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) } + [.plainText]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let cues = (try? Data(contentsOf: url)).map(SubtitleFile.parse) ?? []
            if cues.isEmpty {
                failure = "\(url.lastPathComponent) isn't an SRT or WebVTT file."
            } else {
                failure = nil
                external = ExternalSubtitles(label: url.lastPathComponent, cues: cues)
            }
        }
    }

    private var languageList: String {
        subtitles.languages.map { Locale.current.localizedString(forIdentifier: $0) ?? $0 }.formatted(.list(type: .or))
    }

    private func label(_ result: SubtitleResult) -> String { "\(result.languageName) · OpenSubtitles" }

    private func detail(_ result: SubtitleResult) -> String {
        var parts: [String] = []
        if let n = result.attributes.downloadCount { parts.append("\(n.formatted()) downloads") }
        if result.attributes.hearingImpaired == true { parts.append("SDH") }
        if result.isMachineMade { parts.append("Machine-translated") }
        if let uploader = result.attributes.uploader?.name { parts.append("by \(uploader)") }
        return parts.joined(separator: " · ")
    }

    private func search() async {
        guard subtitles.isAvailable, !searched else { return }
        searching = true
        defer { searching = false; searched = true }
        do {
            results = try await subtitles.search(identity?.subtitleQuery ?? SubtitleQuery(query: title))
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func use(_ result: SubtitleResult) {
        loading = result.id
        failure = nil
        Task {
            defer { loading = nil }
            do {
                external = ExternalSubtitles(label: label(result), cues: try await subtitles.cues(for: result))
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
