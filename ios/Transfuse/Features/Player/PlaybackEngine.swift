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
    /// Playing on another screen, which fetches the stream itself.
    private(set) var isOnOtherScreen = false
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

    /// Set while a seek of yours is loading: the rate to go on at once it lands, 0 to stay paused.
    @ObservationIgnored private var rateAfterSeek: Float?
    /// Counts seeks, so that only the latest one is acted on.
    @ObservationIgnored private var seekNumber = 0
    @ObservationIgnored private var seekingToStart = false
    @ObservationIgnored private var startTime: TimeInterval?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// `ahead`: seconds to keep loaded past the picture. Skips that stay within it need no new download.
    convenience init(url: URL, start: TimeInterval, ahead: TimeInterval = 30) {
        let item = AVPlayerItem(url: url)
        self.init(player: AVPlayer(playerItem: item), item: item, start: start, options: [])
        item.preferredForwardBufferDuration = ahead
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
            player.observe(\.isExternalPlaybackActive, options: options) { [weak self] player, _ in
                let active = player.isExternalPlaybackActive
                Task { @MainActor in self?.isOnOtherScreen = active }
            },
            player.observe(\.timeControlStatus, options: options) { [weak self] player, _ in
                let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                Task { @MainActor in
                    self?.statusChanged()
                    if waiting { await self?.endIfStuck() }
                }
            },
        ]
    }

    private func statusChanged() {
        // Held for a seek isn't paused: it goes on by itself.
        isPaused = player.timeControlStatus == .paused && (rateAfterSeek ?? 0) == 0
        isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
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
        // Until a seek lands the player still tells the old time, which would undo the move.
        if time.isNumeric && !seekingToStart && rateAfterSeek == nil { currentTime = time.seconds }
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
        if rateAfterSeek != nil {
            rateAfterSeek = Float(rate)
            statusChanged()
        } else {
            player.playImmediately(atRate: Float(rate))
        }
    }

    func pause() {
        if rateAfterSeek != nil { rateAfterSeek = 0 }
        player.pause()
        statusChanged()
    }

    func setRate(_ rate: Double) {
        player.defaultRate = Float(rate)
        if let held = rateAfterSeek {
            if held != 0 { rateAfterSeek = Float(rate) }
        } else if player.rate != 0 {
            player.rate = Float(rate)
        }
    }

    /// Moves to `seconds`. The picture holds until the new place has loaded, rather than playing on
    /// from the old one, and `currentTime` is the new place from the start. `loosely` may land a
    /// second or two off, where the video can start at once.
    func seek(to seconds: TimeInterval, loosely: Bool = false) {
        // Just short of the end, so that playing on from there reaches it.
        let target = max(0, duration > 1 ? min(seconds, duration - 1) : seconds)
        currentTime = target
        guard player.currentItem?.status == .readyToPlay else {
            // Too early to seek: start there instead.
            startTime = target
            seekingToStart = true
            return
        }
        // A seek of your own replaces the resume.
        startTime = nil
        seekingToStart = false
        seekNumber += 1
        if rateAfterSeek == nil {
            rateAfterSeek = player.rate
            player.pause()
        }
        // Near the end, loosely could land on the last frame.
        land(target, loosely: loosely && target < duration - 5, number: seekNumber)
        showWait(number: seekNumber)
    }

    private func land(_ target: TimeInterval, loosely: Bool, number: Int, attempt: Int = 1) {
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: loosely ? 1 : 0, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: loosely ? 2 : 0.5, preferredTimescale: 600)) { [weak self] finished in
            Task { @MainActor in
                // A newer seek takes over from this one.
                guard let self, self.seekNumber == number else { return }
                if !finished && attempt < 5 {
                    try? await Task.sleep(for: .milliseconds(300))
                    if self.seekNumber == number { self.land(target, loosely: loosely, number: number, attempt: attempt + 1) }
                    return
                }
                let rate = self.rateAfterSeek ?? 0
                self.rateAfterSeek = nil
                if rate != 0 { self.player.playImmediately(atRate: rate) }
                self.statusChanged()
            }
        }
    }

    /// A seek that takes a moment shows the spinner.
    private func showWait(number: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.seekNumber == number, self.rateAfterSeek != nil else { return }
            self.isBuffering = true
        }
    }

    /// Stops playback and releases observers (call when the player closes).
    func stop() {
        seekNumber += 1
        rateAfterSeek = nil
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
