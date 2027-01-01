import MediaPlayer

/// The Lock Screen and Control Center while a video is open.
@MainActor
final class VideoNowPlaying {
    struct Info: Equatable {
        var title: String
        var subtitle: String
        var isLive: Bool
        var duration: TimeInterval
        var position: TimeInterval
        /// 0 while paused.
        var rate: Double
    }

    struct Actions {
        var play: @MainActor () -> Void
        var pause: @MainActor () -> Void
        var toggle: @MainActor () -> Void
        var skip: @MainActor (TimeInterval) -> Void
        var seek: @MainActor (TimeInterval) -> Void
        /// Channel up (1) or down (-1); nil when this isn't a channel.
        var channel: (@MainActor (Int) -> Void)?
    }

    /// The player shown last. A new one appears before the old one goes, which mustn't clear it.
    private static weak var owner: VideoNowPlaying?
    private var targets: [(MPRemoteCommand, Any)] = []

    func begin(isLive: Bool, actions: Actions) {
        end()
        Self.owner = self
        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { _ in actions.play() }
        add(center.pauseCommand) { _ in actions.pause() }
        add(center.togglePlayPauseCommand) { _ in actions.toggle() }
        center.skipForwardCommand.preferredIntervals = [10]
        add(center.skipForwardCommand) { _ in actions.skip(10) }
        center.skipBackwardCommand.preferredIntervals = [10]
        add(center.skipBackwardCommand) { _ in actions.skip(-10) }
        add(center.changePlaybackPositionCommand) { event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { actions.seek(event.positionTime) }
        }
        if let channel = actions.channel {
            add(center.nextTrackCommand) { _ in channel(1) }
            add(center.previousTrackCommand) { _ in channel(-1) }
        }
        // A channel gets previous / next; anything else, skip back and forward.
        center.nextTrackCommand.isEnabled = actions.channel != nil
        center.previousTrackCommand.isEnabled = actions.channel != nil
        center.skipForwardCommand.isEnabled = actions.channel == nil
        center.skipBackwardCommand.isEnabled = actions.channel == nil
        center.changePlaybackPositionCommand.isEnabled = !isLive
        center.changePlaybackRateCommand.isEnabled = false
    }

    func update(_ info: Info) {
        guard Self.owner === self else { return }
        var values: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.subtitle,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: info.isLive,
            MPNowPlayingInfoPropertyPlaybackRate: info.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if !info.isLive {
            values[MPMediaItemPropertyPlaybackDuration] = info.duration
            values[MPNowPlayingInfoPropertyElapsedPlaybackTime] = info.position
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = values
    }

    func end() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        guard Self.owner === self else { return }
        Self.owner = nil
        let center = MPRemoteCommandCenter.shared()
        // As the audio player set them up.
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipBackwardCommand.preferredIntervals = [15]
        center.changePlaybackPositionCommand.isEnabled = true
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func add(_ command: MPRemoteCommand, _ run: @escaping @MainActor (MPRemoteCommandEvent) -> Void) {
        let target = command.addTarget { event in
            MainActor.assumeIsolated { run(event) }
            return .success
        }
        targets.append((command, target))
    }
}
