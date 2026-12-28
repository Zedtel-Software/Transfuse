import SwiftUI

/// Up to four live channels at once, each with its own session on the server (and so its own
/// tuner). Tap a tile to hear it.
struct MultiviewView: View {
    private struct Tile: Identifiable {
        var channel: Channel
        /// nil for IPTV channels, which have no server session.
        var session: ServerLiveSession?
        var engine: PlaybackEngine
        var id: String { channel.key }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tiles: [Tile] = []
    @State private var audioID: String?
    @State private var tuning = false
    @State private var failure: String?
    @State private var closed = false

    private static let limit = 4

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GlassCircleButton(systemImage: "xmark", size: 40, label: "Close Multiview") { dismiss() }
                Spacer()
                if tuning { ProgressView().tint(.white) }
                Menu {
                    ForEach(choices) { channel in
                        Button(channel.label) { add(channel) }
                    }
                } label: {
                    Label("Add Channel", systemImage: "plus").font(.zed(14, .semibold)).padding(.horizontal, 6).padding(.vertical, 5)
                }
                .buttonStyle(.glass)
                .disabled(tiles.count >= Self.limit || tuning || choices.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            if tiles.isEmpty {
                ContentUnavailableView("No channels yet", systemImage: "rectangle.split.2x2",
                                       description: Text("Add up to \(Self.limit) channels. Each one is its own stream."))
                    .frame(maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let columns = tiles.count == 1 ? 1 : (geo.size.width > geo.size.height || tiles.count > 2 ? 2 : 1)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                        ForEach(tiles) { tile in view(tile) }
                    }
                    .padding(6)
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden(true)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .alert("Multiview", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .task {
            // Keep the server's sessions (and their tuners) while this screen is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                for tile in tiles {
                    guard let session = tile.session else { continue }
                    do {
                        try await model.server.keepAlive(session)
                    } catch let error as ServerError where error.status == 410 {
                        remove(tile)
                        failure = "\(tile.channel.name) ended."
                    } catch {}
                }
            }
        }
        .onDisappear {
            closed = true
            for tile in tiles { remove(tile) }
        }
    }

    /// Favorites first, then the rest of the lineup, without what's already on screen.
    private var choices: [Channel] {
        let favorite = Set(model.favorites.map(\.key))
        let open = Set(tiles.map(\.id))
        let channels = model.liveChannels.filter { !open.contains($0.key) }
        return channels.filter { favorite.contains($0.key) } + channels.filter { !favorite.contains($0.key) }
    }

    private func view(_ tile: Tile) -> some View {
        PlayerLayerView(player: tile.engine.player)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Label(tile.channel.label, systemImage: audioID == tile.id ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.zed(12, .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                Button { remove(tile) } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel("Close \(tile.channel.name)")
            }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(audioID == tile.id ? Palette.accent : .clear, lineWidth: 3))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { listen(to: tile.id) }
    }

    private func listen(to id: String?) {
        audioID = id
        for tile in tiles { tile.engine.player.isMuted = tile.id != id }
    }

    private func add(_ channel: Channel) {
        if let url = channel.streamURL { return show(channel, url: url, session: nil) }
        tuning = true
        Task {
            defer { tuning = false }
            do {
                let video = try await model.server.watchLive(channel)
                guard let url = video.url, let session = video.liveSession else { return }
                // The screen may have closed while the server was tuning.
                guard !closed else { return await model.server.leave(session) }
                show(channel, url: url, session: session)
            } catch let error as ServerError where error.status == 409 {
                failure = "All \(model.server.tuners) tuners are busy."
            } catch {
                failure = "Couldn't tune \(channel.name). \(error.localizedDescription)"
            }
        }
    }

    private func show(_ channel: Channel, url: URL, session: ServerLiveSession?) {
        let engine = PlaybackEngine(url: url, start: 0)
        tiles.append(Tile(channel: channel, session: session, engine: engine))
        engine.play()
        listen(to: audioID ?? channel.key)
    }

    private func remove(_ tile: Tile) {
        tile.engine.stop()
        if let session = tile.session { Task { await model.server.leave(session) } }
        tiles.removeAll { $0.id == tile.id }
        if audioID == tile.id { listen(to: tiles.first?.id) }
    }
}
