import SwiftUI

/// Remote for other Jellyfin players (an Apple TV running a Jellyfin app, a TV, a browser):
/// what each is playing, with play/pause, seek, skip and volume.
struct RemoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [JellyfinSession] = []
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if sessions.isEmpty {
                    if loaded || !model.jellyfin.isConnected {
                        ContentUnavailableView("No players found", systemImage: "appletvremote.gen4",
                                               description: Text(model.jellyfin.isConnected ? "Open a Jellyfin app on your TV or computer, signed in as you." : "Connect Jellyfin in Settings, under Sources & Integrations."))
                    } else {
                        ProgressView()
                    }
                } else {
                    List(sessions) { session in row(session) }
                }
            }
            .navigationTitle("Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
            .safeAreaInset(edge: .bottom) {
                if let failure { Text(failure).font(.zCaption).foregroundStyle(Palette.live).padding() }
            }
            .task {
                while !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }

    private func row(_ session: JellyfinSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.deviceName ?? "Player").font(.zed(16, .bold))
                Text(session.client ?? "").font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
            if let item = session.nowPlayingItem {
                Text(item.name).font(.zed(14, .semibold)).lineLimit(2)
                let runtime = max(item.runtime, 1)
                ProgressTrack(value: session.position / runtime)
                Text("\(session.position.clock) / \(item.runtime.clock)").font(.zCaption).monospacedDigit().foregroundStyle(Palette.textSecondary)
                HStack {
                    button("backward.end.fill", "Previous") { try await $0.control(session: session.id, "PreviousTrack") }
                    button("gobackward.10", "Back 10 seconds") { try await $0.control(session: session.id, "Seek", seekTo: max(session.position - 10, 0)) }
                    button(session.playState?.isPaused == true ? "play.fill" : "pause.fill", "Play or pause") { try await $0.control(session: session.id, "PlayPause") }
                    button("goforward.30", "Forward 30 seconds") { try await $0.control(session: session.id, "Seek", seekTo: session.position + 30) }
                    button("forward.end.fill", "Next") { try await $0.control(session: session.id, "NextTrack") }
                    button("stop.fill", "Stop") { try await $0.control(session: session.id, "Stop") }
                }
            } else {
                Text("Nothing playing").font(.zed(13)).foregroundStyle(Palette.textTertiary)
            }
            HStack {
                button("speaker.minus.fill", "Volume down") { try await $0.command(session: session.id, "VolumeDown") }
                button("speaker.slash.fill", "Mute") { try await $0.command(session: session.id, "ToggleMute") }
                button("speaker.plus.fill", "Volume up") { try await $0.command(session: session.id, "VolumeUp") }
            }
        }
        .padding(.vertical, 8)
    }

    private func button(_ image: String, _ label: String, _ action: @escaping (JellyfinAPI) async throws -> Void) -> some View {
        Button {
            guard let api = model.jellyfin.api else { return }
            Task {
                do {
                    try await action(api)
                    await refresh()
                } catch {
                    failure = error.localizedDescription
                }
            }
        } label: {
            Image(systemName: image).frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private func refresh() async {
        guard let api = model.jellyfin.api else { return }
        do {
            sessions = try await api.remoteSessions()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        loaded = true
    }
}
