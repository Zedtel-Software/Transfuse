import AVFoundation
import Observation

/// The muted preview: one stream, shown by whichever screen is in front (the guide, then
/// Program Info), and handed to the player by Watch Live so nothing is tuned twice.
@MainActor
@Observable
final class LivePreview {
    private(set) var player: AVPlayer?
    /// `Channel.key` of what is tuned or tuning.
    private(set) var channelKey: String?

    /// The view that wants it.
    @ObservationIgnored private var viewer: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What was tuned, for the player to take over.
    @ObservationIgnored private var video: PlayableVideo?
    @ObservationIgnored private var server: ServerConnection?
    /// Given up by `handOver`, until the player `claim`s it.
    @ObservationIgnored private var handed: (url: URL, player: AVPlayer)?

    func show(_ channel: Channel, for view: UUID, server: ServerConnection) {
        viewer = view
        guard channel.key != channelKey else { return }
        stop()
        self.server = server
        channelKey = channel.key
        task = Task { await run(channel, server: server) }
    }

    /// `view` is done with it. Another screen may be about to ask for the same channel, so it
    /// stays a moment.
    func hide(for view: UUID) {
        guard viewer == view else { return }
        viewer = nil
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if viewer == nil { stop() }
        }
    }

    /// Watch Live on the previewed channel: what to play, with the running player kept for
    /// `claim`. Nil when the channel has to be tuned after all.
    func handOver(_ channel: Channel) -> PlayableVideo? {
        guard channel.key == channelKey, let player, let video, let url = video.url,
              player.currentItem?.status != .failed else { return nil }
        // Tuned before the channel could be rewound: tuning again may get Time Warp.
        if let session = video.liveSession, UserDefaults.standard.bool(forKey: "timeWarp"), (session.rewindMinutes ?? 0) == 0 {
            return nil
        }
        handed = (url, player)
        task?.cancel()
        task = nil
        self.player = nil
        self.video = nil
        channelKey = nil
        return video
    }

    /// The handed-over player, if it is playing this address.
    func claim(_ url: URL) -> AVPlayer? {
        guard let handed, handed.url == url else { return nil }
        self.handed = nil
        return handed.player
    }

    private func run(_ channel: Channel, server: ServerConnection) async {
        // Don't start a stream for every row you pass over.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        if let url = channel.streamURL {
            play(PlayableVideo(title: channel.name, subtitle: "", isLive: true, duration: 1, position: 0, url: url))
            return
        }
        guard var tuned = try? await server.watchLive(channel), let session = tuned.liveSession else {
            // Asking again tries again.
            if !Task.isCancelled { channelKey = nil }
            return
        }
        guard !Task.isCancelled else { return leave(session, of: server) }
        tuned.channelKey = channel.key
        play(tuned)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            do {
                try await server.keepAlive(session)
            } catch let error as ServerError where error.status == 410 {
                stop()
                return
            } catch {}
        }
    }

    private func play(_ video: PlayableVideo) {
        guard let url = video.url else { return }
        let next = AVPlayer(url: url)
        next.isMuted = true
        next.allowsExternalPlayback = false
        next.preventsDisplaySleepDuringVideoPlayback = false
        next.play()
        Task { await next.startAtOnce() }
        self.video = video
        player = next
    }

    private func stop() {
        task?.cancel()
        task = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if let session = video?.liveSession, let server { leave(session, of: server) }
        video = nil
        channelKey = nil
    }

    /// Stay a moment after moving on: tapping to watch then joins the stream already running.
    private func leave(_ session: ServerLiveSession, of server: ServerConnection) {
        Task {
            try? await Task.sleep(for: .seconds(10))
            await server.leave(session)
        }
    }
}
