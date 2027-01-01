import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Real audio playback for music (Jellyfin) and, later, podcasts and radio: a queue on AVPlayer,
/// Lock Screen / Control Center controls, and Jellyfin playback reports. AppModel's
/// `nowPlaying` / `audioPosition` / `isAudioPlaying` read from it once something is queued, so
/// the design's Now Playing screens and mini player drive the real thing.
@MainActor
@Observable
final class AudioPlayer {
    enum Source: Hashable {
        case url(URL)
        case jellyfin(JellyfinItem)
        case podcast(PodcastItem)
        /// A live web radio stream (playbackURL is the resolved stream).
        case radio(WebRadioStation)
    }

    struct Item: Identifiable, Hashable {
        let id = UUID()
        var track: Track
        var source: Source
        /// Resume point (podcasts).
        var startAt: TimeInterval = 0
        /// Plays this instead of the source's own URL (a Diffuse server relay through a VPN exit).
        var playbackURL: URL? = nil
    }

    typealias Repeat = PlayQueue<Item>.Repeat

    /// Order, shuffle and repeat (see PlayQueue).
    private var playQueue = PlayQueue<Item>()
    var queue: [Item] { playQueue.items }
    var index: Int { playQueue.index }
    var isShuffled: Bool { playQueue.isShuffled }
    var repeatMode: Repeat {
        get { playQueue.repeatMode }
        set { playQueue.repeatMode = newValue }
    }
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isPlaying = false
    private(set) var isLoading = false
    private(set) var failure: String?
    /// Playback speed (podcasts); music queues reset it to 1×.
    var rate: Double = 1 {
        didSet {
            if isPlaying { player.rate = Float(rate) }
            updateNowPlaying()
        }
    }

    var current: Item? { playQueue.current }
    var hasQueue: Bool { current != nil }
    var hasNext: Bool { playQueue.hasNext }
    /// The Jellyfin song playing, for likes, playlists and lyrics.
    var currentJellyfinItem: JellyfinItem? {
        if case .jellyfin(let item)? = current?.source { return item }
        return nil
    }
    var currentRadio: WebRadioStation? {
        if case .radio(let station)? = current?.source { return station }
        return nil
    }
    /// Live: no length, no scrubbing.
    var isLive: Bool { currentRadio != nil }
    /// "Artist - Title" from the stream's ICY metadata, when the station sends it.
    private(set) var streamTitle: String?
    @ObservationIgnored private let metadata = MetadataReceiver()

    /// Ads and other marked stretches of the episode playing (from PinePods).
    /// What PinePods marked in the episode playing, as it sent it.
    var found: [PinePodsAPI.Segment] = []

    /// A marked ad with your correction, if any, on top.
    struct Ad: Identifiable {
        var id: String
        var segment: PinePodsAPI.Segment
        var corrected = false
        var rejected = false
    }

    /// Your fixes, kept on this device: [start, end], or empty for "not an ad".
    private(set) var adFixes = UserDefaults.standard.dictionary(forKey: "adFixes") as? [String: [Double]] ?? [:]

    var ads: [Ad] {
        guard let episode = currentPodcast else { return [] }
        return found.filter { $0.kind == "ad" }.map { segment in
            var ad = Ad(id: "\(episode.audioURL.absoluteString)|\(Int(segment.start_time))", segment: segment)
            if let fix = adFixes[ad.id] {
                ad.corrected = true
                if fix.count == 2 {
                    ad.segment.start_time = fix[0]
                    ad.segment.end_time = fix[1]
                    ad.segment.status = "confirmed"
                } else {
                    ad.rejected = true
                }
            }
            return ad
        }
    }

    /// `nil` goes back to what PinePods found; an empty array means it isn't an ad.
    func fixAd(_ id: String, _ times: [Double]?) {
        adFixes[id] = times
        UserDefaults.standard.set(adFixes, forKey: "adFixes")
    }

    var segments: [PinePodsAPI.Segment] { ads.filter { !$0.rejected }.map(\.segment) }

    /// An ad playing now that's still waiting for review, so it's offered rather than skipped.
    var offeredAd: PinePodsAPI.Segment? {
        segments.first { $0.kind == "ad" && $0.status == "pending" && position >= $0.start_time && position < $0.end_time - 1 }
    }

    var currentPodcast: PodcastItem? {
        if case .podcast(let episode)? = current?.source { return episode }
        return nil
    }
    /// Sleep Mode "end of episode": stop when the current item ends instead of moving on.
    var stopsAfterCurrent = false
    @ObservationIgnored var onStoppedForSleep: (@MainActor () -> Void)?
    /// Saves podcast listening positions (set by AppModel to the podcast library).
    @ObservationIgnored var onPodcastProgress: (@MainActor (PodcastItem, TimeInterval, TimeInterval?) -> Void)?
    @ObservationIgnored private var lastPodcastSave = Date.distantPast

    /// What follows the current item.
    var upcoming: ArraySlice<Item> { playQueue.upcoming }

    /// Resolves Jellyfin streams and receives playback reports.
    @ObservationIgnored weak var jellyfin: JellyfinConnection?
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var stream: JellyfinStream?
    @ObservationIgnored private var lastReport = Date.distantPast
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []
    /// A call or alarm stopped playback that should carry on afterwards.
    @ObservationIgnored private var resumeAfterInterruption = false
    /// A video is open: an interruption ending mustn't start audio over it.
    @ObservationIgnored var heldForVideo = false {
        // The video had the Lock Screen: take it back.
        didSet { if oldValue && !heldForVideo { updateNowPlaying() } }
    }

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item != nil, item === self.player.currentItem else { return }
                self.trackFinished()
            }
        }
        setUpRemoteCommands()
        watchAudioSession()
        metadata.onTitle = { [weak self] title in
            MainActor.assumeIsolated {
                guard let self, self.isLive else { return }
                self.streamTitle = title
                self.updateNowPlaying()
            }
        }
    }

    // MARK: Calls, alarms and headphones

    private func watchAudioSession() {
        let center = NotificationCenter.default
        sessionObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    guard self.isPlaying else { return }
                    self.resumeAfterInterruption = true
                    self.pause()
                case .ended:
                    if self.resumeAfterInterruption && options.contains(.shouldResume) && !self.heldForVideo {
                        try? AVAudioSession.sharedInstance().setActive(true)
                        self.play()
                    }
                    self.resumeAfterInterruption = false
                default: break
                }
            }
        })
        // Headphones unplugged or a speaker gone: don't carry on out loud.
        sessionObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.pause()
            }
        })
    }

    // MARK: Queue

    /// Replaces the queue and starts playing at `start`.
    func play(_ items: [Item], startAt start: Int = 0) {
        guard !items.isEmpty else { return }
        reportStopped()
        playQueue.replace(with: items, startAt: start)
        if case .podcast = items[playQueue.index].source {} else { rate = 1 }
        load(playQueue.index)
    }

    /// Inserts `items` right after the current one (or starts them when nothing is queued).
    func playNext(_ items: [Item]) {
        guard hasQueue else { return play(items) }
        playQueue.insertNext(items)
        updateNowPlaying()
    }

    /// Appends `items` to the end of the queue.
    func addToQueue(_ items: [Item]) {
        guard hasQueue else { return play(items) }
        playQueue.append(items)
        updateNowPlaying()
    }

    /// Shuffles what's still to come (the current song keeps playing); off restores the order.
    func toggleShuffle() {
        playQueue.toggleShuffle()
        updateNowPlaying()
    }

    func cycleRepeat() { playQueue.cycleRepeat() }

    func next() {
        guard let i = playQueue.nextIndex() else { return }
        reportStopped()
        load(i)
    }

    /// Restarts the track, or goes back one when near the start (like Music).
    func previous() {
        if let i = playQueue.previousIndex(position: position) {
            reportStopped()
            load(i)
        } else {
            seek(to: 0)
        }
    }

    func play() {
        guard hasQueue else { return }
        player.playImmediately(atRate: Float(rate))
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
        savePodcastProgress()
        if !ignoresProgress, let stream { Task { await jellyfin?.reportProgress(stream, position: position, paused: true) } }
    }

    /// −15 / +30 seconds (podcasts).
    func skip(by seconds: TimeInterval) { seek(to: position + seconds) }

    func toggle() { isPlaying ? pause() : play() }

    func seek(to seconds: TimeInterval) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        position = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        updateNowPlaying()
    }

    /// Stops and clears the queue (the mini player falls back to the design's demo).
    func stop() {
        reportStopped()
        onStopped?()
        loading?.cancel()
        titles?.cancel()
        player.replaceCurrentItem(with: nil)
        playQueue.clear()
        isLoading = false
        position = 0
        duration = 0
        isPlaying = false
        if !heldForVideo { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    }

    // MARK: Loading

    @ObservationIgnored private var titles: Task<Void, Never>?

    /// The player doesn't pass on most stations' song titles, so ask the stream every so often.
    private func watchTitles(_ url: URL) {
        titles = Task { [weak self] in
            while !Task.isCancelled {
                if let title = await ICY.currentTitle(of: url), !Task.isCancelled, let self, title != self.streamTitle {
                    self.streamTitle = title
                    self.updateNowPlaying()
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func load(_ i: Int) {
        // The last song stops now, not when the next one has arrived.
        player.pause()
        player.replaceCurrentItem(with: nil)
        titles?.cancel()
        playQueue.move(to: i)
        position = 0
        found = []
        duration = queue[i].track.duration
        failure = nil
        stream = nil
        artwork = nil
        isLoading = true
        // Meant to play: pausing while it loads turns this off.
        isPlaying = true
        streamTitle = nil
        loading?.cancel()
        let item = queue[i]
        updateNowPlaying()
        loading = Task {
            // Nothing is playing while it loads: ask not to be suspended in the background.
            let background = BackgroundTime()
            defer { background.end() }
            do {
                let url: URL
                switch item.source {
                case .url(let direct):
                    url = item.playbackURL ?? direct
                case .jellyfin(let jellyfinItem):
                    guard let api = jellyfin?.api else { throw ServerError(status: 0, message: "Not signed in to Jellyfin.") }
                    let resolved = try await api.stream(for: jellyfinItem)
                    stream = resolved
                    url = resolved.url
                case .podcast(let episode):
                    url = item.playbackURL ?? episode.audioURL
                case .radio(let station):
                    url = item.playbackURL ?? station.streamURL
                }
                guard !Task.isCancelled, current?.id == item.id else { return }
                let playerItem = AVPlayerItem(url: url)
                // Spoken word stays clear when sped up.
                playerItem.audioTimePitchAlgorithm = .timeDomain
                // Song titles from Icecast / SHOUTcast metadata (when the station sends them).
                let output = AVPlayerItemMetadataOutput(identifiers: nil)
                output.setDelegate(metadata, queue: .main)
                playerItem.add(output)
                player.replaceCurrentItem(with: playerItem)
                if case .radio = item.source {
                    watchTitles(url)
                } else {
                    Task { await AudioEQ.attach(to: playerItem) }
                }
                if item.startAt > 0 {
                    position = item.startAt
                    _ = await player.seek(to: CMTime(seconds: item.startAt, preferredTimescale: 600))
                    guard !Task.isCancelled, current?.id == item.id else { return }
                }
                isLoading = false
                if isPlaying { player.playImmediately(atRate: Float(rate)) }
                updateNowPlaying()
                loadArtwork(item.track.artwork)
                if !ignoresProgress, let stream { await jellyfin?.reportStart(stream, position: 0) }
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                isPlaying = false
                failure = "Couldn't play “\(item.track.title)”. \(error.localizedDescription)"
            }
        }
    }

    private func tick(_ time: CMTime) {
        guard time.isNumeric, !isLoading else { return }
        position = time.seconds
        if isPlaying, let skip = segments.first(where: {
            ($0.status == nil || $0.status == "active" || $0.status == "confirmed"
                || $0.status == "pending" && UserDefaults.standard.bool(forKey: "autoSkipAds")) && $0.kind == "ad"
                && position >= $0.start_time && position < $0.end_time - 1
        }) {
            seek(to: skip.end_time)
            return
        }
        if !isLive, let d = player.currentItem?.duration, d.isNumeric, d.seconds > 0 { duration = d.seconds }
        if !ignoresProgress, let stream, isPlaying, Date().timeIntervalSince(lastReport) > 10 {
            lastReport = Date()
            let at = position
            Task { await jellyfin?.reportProgress(stream, position: at, paused: false) }
        }
        if currentPodcast != nil, isPlaying, Date().timeIntervalSince(lastPodcastSave) > 5 { savePodcastProgress() }
    }

    @ObservationIgnored private var ignoresProgress = false

    @ObservationIgnored var onStopped: (() -> Void)?

    func setIgnoresProgress(_ on: Bool) {
        if on {
            savePodcastProgress()
            if let stream { let at = position, playing = isPlaying; Task { await jellyfin?.reportProgress(stream, position: at, paused: !playing) } }
        }
        ignoresProgress = on
    }

    private func savePodcastProgress(at seconds: TimeInterval? = nil) {
        // While loading, the position isn't this episode's yet.
        guard !ignoresProgress, !isLoading, let episode = currentPodcast else { return }
        lastPodcastSave = Date()
        onPodcastProgress?(episode, seconds ?? position, duration > 0 ? duration : nil)
    }

    private func trackFinished() {
        reportStopped(at: duration)
        if stopsAfterCurrent {
            stopsAfterCurrent = false
            isPlaying = false
            position = duration
            updateNowPlaying()
            onStoppedForSleep?()
        } else if let i = playQueue.indexAfterFinishing() {
            load(i)
        } else {
            isPlaying = false
            position = duration
            updateNowPlaying()
        }
    }

    private func reportStopped(at seconds: TimeInterval? = nil) {
        savePodcastProgress(at: seconds)
        guard let stream else { return }
        let at = seconds ?? position
        self.stream = nil
        guard !ignoresProgress else { return }
        Task { await jellyfin?.reportStopped(stream, position: at) }
    }

    // MARK: Lock Screen & Control Center

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.previous() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.skip(by: 30) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.own?.skip(by: -15) }
            return .success
        }
        center.changePlaybackRateCommand.supportedPlaybackRates = [0.75, 1, 1.25, 1.5, 2]
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            let rate = Double(event.playbackRate)
            MainActor.assumeIsolated { self?.own?.rate = rate }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            MainActor.assumeIsolated { self?.own?.seek(to: time) }
            return .success
        }
    }

    /// This player, unless a video has the remote controls.
    private var own: AudioPlayer? { heldForVideo ? nil : self }

    private func updateNowPlaying() {
        guard !heldForVideo else { return }
        guard let track = current?.track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: isLive ? (streamTitle ?? track.title) : track.title,
            MPMediaItemPropertyArtist: isLive && streamTitle != nil ? track.title : track.artist,
            MPNowPlayingInfoPropertyIsLiveStream: isLive,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // Podcasts get ±15/30 s on the Lock Screen; music gets previous / next.
        let spoken = currentPodcast != nil
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.isEnabled = spoken
        center.skipBackwardCommand.isEnabled = spoken
        center.changePlaybackRateCommand.isEnabled = spoken
        center.nextTrackCommand.isEnabled = !spoken || hasNext
        center.previousTrackCommand.isEnabled = !spoken
    }

    private func loadArtwork(_ url: URL?) {
        guard let url else { return }
        let id = current?.id
        Task {
            guard let image = await ArtworkCache.shared.image(for: url), current?.id == id else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }
}

/// Receives timed metadata; reports a stream's current title (ICY StreamTitle, else the
/// common title).
private final class MetadataReceiver: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    var onTitle: ((String) -> Void)?

    func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        let items = groups.flatMap(\.items)
        guard let item = items.first(where: { $0.identifier == .icyMetadataStreamTitle }) ?? items.first(where: { $0.commonKey == .commonKeyTitle })
        else { return }
        Task { @MainActor [weak self] in
            guard let value = try? await item.load(.stringValue) else { return }
            let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { self?.onTitle?(title) }
        }
    }
}

/// A request to keep running in the background for a moment, given up when the system says so.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
