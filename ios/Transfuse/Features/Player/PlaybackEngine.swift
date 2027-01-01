import AVFoundation
import Observation
import SwiftUI
import UIKit

/// AVPlayer behind `PlayerView` for real streams (Diffuse HLS). The player's own
/// controls stay in SwiftUI; this reports time and buffering, and takes play/pause/seek.
@MainActor
@Observable
final class PlaybackEngine {
    let player: AVPlayer
    private(set) var currentTime: TimeInterval = 0
    /// Known length: the item's duration once the playlist has ENDLIST, or how far a
    /// still-recording (EVENT) playlist reaches.
    private(set) var duration: TimeInterval = 0
    private(set) var isBuffering = true
    /// Stopped, whether from here or by the system (the screen locking, say).
    private(set) var isPaused = false
    private(set) var failure: String?
    /// The video reached its end.
    private(set) var ended = false
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// The stream's own audio and subtitle tracks (HLS renditions or tracks in the file).
    struct MediaOption: Identifiable, Hashable {
        var id: Int
        var name: String
        var detail: String?
        /// The option's own name and language tag, for matching.
        var title: String
        var language: String?
    }
    private(set) var audioOptions: [MediaOption] = []
    private(set) var subtitleOptions: [MediaOption] = []
    private(set) var selectedAudio: Int?
    /// nil = subtitles off.
    private(set) var selectedSubtitle: Int?
    /// A subtitle rendition the app knows from elsewhere (Jellyfin's track list).
    struct SubtitleTarget {
        var title: String
        var language: String?
        /// Position among the stream's renditions, used when `count` matches what loaded.
        var ordinal: Int
        var count: Int
    }
    enum SubtitleWish { case off, track(SubtitleTarget) }
    /// Subtitles to choose once the tracks load (nil leaves AVPlayer's automatic choice).
    @ObservationIgnored var subtitleOnLoad: SubtitleWish?
    @ObservationIgnored private var audioGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var subtitleGroup: AVMediaSelectionGroup?

    @ObservationIgnored private var seekingToStart = false
    @ObservationIgnored private var startTime: TimeInterval?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    convenience init(url: URL, start: TimeInterval) {
        let item = AVPlayerItem(url: url)
        self.init(player: AVPlayer(playerItem: item), item: item, start: start, options: [])
    }

    /// Takes over a player that is already running (the muted preview): same stream, no second tune.
    convenience init?(adopting player: AVPlayer) {
        guard let item = player.currentItem else { return nil }
        player.isMuted = false
        player.preventsDisplaySleepDuringVideoPlayback = true
        // .initial: it may be playing already, with its tracks ready.
        self.init(player: player, item: item, start: 0, options: [.initial])
    }

    private init(player: AVPlayer, item: AVPlayerItem, start: TimeInterval, options: NSKeyValueObservingOptions) {
        item.preferredForwardBufferDuration = 30
        self.player = player
        player.allowsExternalPlayback = true // AirPlay
        if start > 0 {
            // Report the start time until the seek lands, so the UI doesn't jump back to 0.
            // The seek itself waits until the item is ready: before that, HLS drops it.
            currentTime = start
            seekingToStart = true
            startTime = start
        }

        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended = true }
        }

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.update(time) }
        }
        observations = [
            item.observe(\.status, options: options) { [weak self] item, _ in
                let failed = item.status == .failed
                let ready = item.status == .readyToPlay
                let message = item.error?.localizedDescription
                Task { @MainActor in
                    if failed { self?.failure = message ?? "This video can't be played." }
                    if ready {
                        self?.seekToStart()
                        await self?.loadMediaOptions()
                    }
                }
            },
            player.observe(\.timeControlStatus, options: options) { [weak self] player, _ in
                let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                let paused = player.timeControlStatus == .paused
                Task { @MainActor in
                    self?.isPaused = paused
                    self?.isBuffering = waiting
                    if waiting { await self?.endIfStuck() }
                }
            },
        ]
    }

    /// Waiting for more within seconds of the end, with nothing more coming.
    private func endIfStuck() async {
        let at = currentTime
        guard duration > 60, duration - at < 10 else { return }
        try? await Task.sleep(for: .seconds(4))
        if isBuffering && abs(currentTime - at) < 0.5 { ended = true }
    }

    /// HLS can drop or interrupt a seek made as playback begins, so check that it landed and
    /// ask again if not. Until it does, `currentTime` stays at the resume point, so that's what
    /// gets saved, never the start of the file.
    private func seekToStart(attempt: Int = 1) {
        guard let start = startTime else { return }
        player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.startTime != nil else { return }
                if finished && abs(self.player.currentTime().seconds - start) < 10 {
                    self.startTime = nil
                    self.seekingToStart = false
                } else if attempt < 10 {
                    try? await Task.sleep(for: .milliseconds(500))
                    self.seekToStart(attempt: attempt + 1)
                }
            }
        }
    }

    private func update(_ time: CMTime) {
        if time.isNumeric && !seekingToStart { currentTime = time.seconds }
        guard let item = player.currentItem else { return }
        if item.duration.isNumeric && item.duration.seconds > 0 {
            duration = item.duration.seconds
        } else if let end = item.seekableTimeRanges.last?.timeRangeValue.end, end.isNumeric {
            duration = end.seconds
        }
    }

    // MARK: Audio & subtitles

    func loadMediaOptions() async {
        guard let item = player.currentItem else { return }
        let asset = item.asset
        if let group = try? await asset.loadMediaSelectionGroup(for: .audible) {
            audioGroup = group
            audioOptions = group.options.enumerated().map { MediaOption(id: $0.offset, name: Self.name($0.element), detail: Self.detail($0.element), title: $0.element.displayName, language: $0.element.extendedLanguageTag) }
            selectedAudio = item.currentMediaSelection.selectedMediaOption(in: group).flatMap { group.options.firstIndex(of: $0) }
        }
        if let group = try? await asset.loadMediaSelectionGroup(for: .legible) {
            subtitleGroup = group
            subtitleOptions = group.options.enumerated().map { MediaOption(id: $0.offset, name: Self.name($0.element), detail: Self.detail($0.element), title: $0.element.displayName, language: $0.element.extendedLanguageTag) }
            selectedSubtitle = item.currentMediaSelection.selectedMediaOption(in: group).flatMap { group.options.firstIndex(of: $0) }
            switch subtitleOnLoad {
            case .off: selectSubtitle(nil)
            case .track(let target): _ = selectSubtitle(target)
            case nil: break
            }
        }
    }

    /// Finds `target` among the loaded options: by name (an HLS rendition's NAME), else by
    /// position when the count matches, else by language. False when the stream lacks it.
    func selectSubtitle(_ target: SubtitleTarget) -> Bool {
        let option = subtitleOptions.first { $0.title == target.title }
            ?? (subtitleOptions.count == target.count && subtitleOptions.indices.contains(target.ordinal) ? subtitleOptions[target.ordinal] : nil)
            ?? target.language.flatMap { language in subtitleOptions.first { $0.language == language } }
        guard let option else { return false }
        selectSubtitle(option.id)
        return true
    }

    func selectAudio(_ id: Int) {
        guard let group = audioGroup, group.options.indices.contains(id) else { return }
        player.currentItem?.select(group.options[id], in: group)
        selectedAudio = id
    }

    func selectSubtitle(_ id: Int?) {
        guard let group = subtitleGroup else { return }
        player.currentItem?.select(id.flatMap { group.options.indices.contains($0) ? group.options[$0] : nil }, in: group)
        selectedSubtitle = id
    }

    private static func name(_ option: AVMediaSelectionOption) -> String {
        if let tag = option.extendedLanguageTag ?? option.locale?.identifier,
           let language = Locale.current.localizedString(forIdentifier: tag) {
            return language.prefix(1).uppercased() + language.dropFirst()
        }
        return option.displayName
    }

    private static func detail(_ option: AVMediaSelectionOption) -> String? {
        var notes: [String] = []
        if option.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility) { notes.append("SDH") }
        if option.hasMediaCharacteristic(.containsOnlyForcedSubtitles) { notes.append("Forced") }
        if option.hasMediaCharacteristic(.describesVideoForAccessibility) { notes.append("Audio description") }
        let name = option.displayName
        if !notes.isEmpty { return notes.joined(separator: " · ") }
        return name == self.name(option) ? nil : name
    }

    func play(rate: Double = 1) {
        player.defaultRate = Float(rate)
        player.playImmediately(atRate: Float(rate))
    }

    func pause() { player.pause() }

    func setRate(_ rate: Double) {
        player.defaultRate = Float(rate)
        if player.rate != 0 { player.rate = Float(rate) }
    }

    func seek(to seconds: TimeInterval) {
        // A seek of your own replaces the resume.
        startTime = nil
        seekingToStart = false
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        currentTime = max(0, seconds)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600))
    }

    /// Stops playback and releases observers (call when the player closes).
    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        observations.forEach { $0.invalidate() }
        observations = []
        player.replaceCurrentItem(with: nil)
    }
}

extension AVPlayer {
    /// A live stream holds on its first frame while AVPlayer works out whether it might stall. The
    /// server already has the first seconds, so start as soon as one has arrived. A later stall
    /// still waits and recovers as usual, and a paused player is left alone.
    @MainActor
    func startAtOnce() async {
        for _ in 0..<150 {
            guard !Task.isCancelled, let item = currentItem, item.status != .failed else { return }
            if timeControlStatus == .playing { return }
            if timeControlStatus == .waitingToPlayAtSpecifiedRate, item.status == .readyToPlay,
               item.loadedTimeRanges.contains(where: { $0.timeRangeValue.duration.seconds >= 1 }) {
                playImmediately(atRate: defaultRate)
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

/// Hosts the AVPlayerLayer.
struct PlayerLayerView: UIViewRepresentable {
    var player: AVPlayer
    var fill = false
    var pip: PictureInPicture? = nil

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        pip?.attach(view.playerLayer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}
