import AVFoundation
import SwiftUI

/// Video player. Portrait iPhone: design 1a "Now Playing". Landscape / iPad: design 2a
/// "Full-screen Player". Live programmes get Time Warp (5a/6a), series get Smart Skip (8a),
/// and the Retromodern theme swaps in the 2000s satellite banner for live TV (11a/12a).
/// Always dark, like the design's cinematic surfaces.
struct PlayerView: View {
    var video: PlayableVideo

    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var position: TimeInterval
    /// Live only: how much of the programme has aired. Advances in real time.
    @State private var liveEdge: TimeInterval
    @State private var isPlaying = true
    @Environment(\.scenePhase) private var scenePhase
    /// Playing when the app left the screen (locking pauses video), so it carries on after.
    @State private var resumesOnReturn = false
    @State private var wasAway = false
    @State private var returnedAt: Date?
    /// The system stopped the video for a sound of its own (a notification, a call).
    enum Interruption { case going, over }
    @State private var interruption: Interruption?
    @State private var speed: Double = 1
    @State private var showsChrome = true
    @State private var isScrubbing = false
    @State private var sheet: PlayerSheet?
    @State private var skipToast: String?
    /// AVPlayer for real streams (`video.url`); the design's placeholder clock otherwise.
    @State private var engine: PlaybackEngine?
    /// Jellyfin: the stream playing now (switching tracks can replace it).
    @State private var jellyfin: JellyfinStream?
    @State private var switchingTracks = false
    /// Your place when you chose not to save it; Jellyfin is told this until you stop.
    @State private var heldPosition: TimeInterval?
    @State private var pip = PictureInPicture()
    @State private var nowPlaying = VideoNowPlaying()
    /// Subtitles from OpenSubtitles or a file, drawn over the video.
    @State private var external: ExternalSubtitles?
    /// Cooking show mode and its pins. Never saved: the next thing you play starts without.
    @State private var isCooking = false
    @State private var pins = CookingPins()

    enum PlayerSheet: String, Identifiable {
        case sleep, subtitles, airplay, chapters, batteries
        var id: String { rawValue }
    }

    init(video: PlayableVideo) {
        self.video = video
        _position = State(initialValue: video.position)
        _liveEdge = State(initialValue: video.position)
        _jellyfin = State(initialValue: video.jellyfin)
    }

    private var theme: ThemeSettings { ThemeSettings.shared }

    /// The stream's length once AVPlayer knows it (it grows while still recording).
    private var duration: TimeInterval {
        if let known = engine?.duration, known > 0 { return known }
        return max(video.duration, 1)
    }

    /// Where a scrub ended up. The seek is asked for here too, as a move of a second or so is
    /// too small for the change in `position` to start one.
    private func jump(to time: TimeInterval) {
        position = time
        engine?.seek(to: time)
    }

    /// Ten seconds back or ahead: soon matters more than the exact frame.
    private func skip(by delta: TimeInterval) {
        let target = min(max(position + delta, 0), duration)
        position = target
        engine?.seek(to: target, loosely: true)
    }

    /// Seconds to keep loaded. Live TV has nothing further ahead to load.
    private var ahead: TimeInterval { video.isLive ? 30 : 90 }

    /// The real video when there is a stream, else the design's placeholder.
    @ViewBuilder private func surface(fullBleed: Bool) -> some View {
        if let engine {
            PlayerLayerView(player: engine.player, pip: pip)
                .overlay(alignment: .bottom) { ExternalSubtitleOverlay(text: external?.text(at: position)) }
                .overlay {
                    if let failure = engine.failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.zed(13, .semibold)).foregroundStyle(.white.opacity(0.85))
                            .padding(16)
                    } else if engine.isBuffering && isPlaying {
                        ProgressView().tint(.white)
                    }
                }
                .overlay {
                    PlayerGestureLayer(isLive: video.isLive, position: position, limit: video.isLive ? liveEdge : duration,
                                       trickplay: video.isLive ? nil : video.trickplay,
                                       onScrub: { jump(to: $0) },
                                       onTap: { withAnimation(.easeInOut(duration: 0.2)) { showsChrome.toggle() } },
                                       onSkip: { if !video.isLive { skip(by: $0) } },
                                       onChannel: changeChannel)
                }
        } else {
            Color.black
        }
    }

    var body: some View {
        published
        .overlay(alignment: .bottomTrailing) { upNextOverlay }
        .overlay(alignment: .topTrailing) { jumpBackButton }
        .task(id: [showsUpNextCard, isPlaying]) { await runCountdown() }
        .onChange(of: engine?.ended) { _, ended in if ended == true { finish() } }
    }

    // In steps: one long chain of modifiers is too much for the compiler to type-check.
    private var framed: some View {
        Group {
            if theme.isRetro && video.isLive {
                RetroLivePlayer(video: video, position: $position, isPlaying: $isPlaying, shown: $showsChrome,
                                liveEdge: liveEdge, engine: engine, pip: pip, onChannel: changeChannel) { dismiss() }
            } else {
                GeometryReader { geo in
                    if geo.size.width > geo.size.height { landscape } else { portrait }
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden(true)
        // The app's own alerts can't appear over the player.
        .alert("Live TV", isPresented: Binding(get: { model.liveError != nil }, set: { if !$0 { model.liveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.liveError ?? "")
        }
        .alert("Couldn't Play", isPresented: Binding(get: { model.playbackError != nil }, set: { if !$0 { model.playbackError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.playbackError ?? "")
        }
        .onChange(of: model.tuningChannel) { _, tuning in
            // Tuned or not, it's no longer tuning.
            if tuning == nil, skipToast?.hasPrefix("Tuning ") == true { withAnimation { skipToast = nil } }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .sleep: SleepModeSheet(episodeRemaining: untilEnd)
            case .subtitles:
                SubtitlesSheet(title: model.showing(video).title, engine: engine, jellyfin: jellyfin, switching: switchingTracks,
                               onAudio: chooseAudio, onSubtitle: chooseSubtitle, identity: video.identity, external: $external,
                               saved: video.savedSubtitles)
            case .airplay: AirPlaySheet()
            case .batteries: BatteriesSheet()
            case .chapters: ChaptersSheet(chapters: video.chapters, duration: duration) { position = $0 }
            }
        }
    }

    private var opened: some View {
        framed
        .onAppear {
            pip.restored = { if isPlaying { self.engine?.play(rate: speed) } }
            guard engine == nil, let url = video.url else { return }
            if external == nil, let saved = video.savedSubtitles.first(where: \.isDefault) {
                external = ExternalSubtitles(saved)
            }
            let engine = model.livePreview.claim(url).flatMap { PlaybackEngine(adopting: $0) }
                ?? PlaybackEngine(url: url, start: video.position, ahead: ahead)
            if let jellyfin { engine.subtitleOnLoad = Self.subtitleWish(for: jellyfin) }
            self.engine = engine
            if isPlaying {
                engine.play(rate: speed)
                if video.isLive { Task { await engine.player.startAtOnce() } }
                scrobble(.start)
            }
            takeRemoteControls()
        }
        .onDisappear {
            let stoppedAt = model.sleep.ignoresProgress ? heldPosition ?? video.position : position
            // Unless another episode or channel has already taken over.
            scrobble(.stop)
            if model.playingVideo == nil {
                model.sleep.cancel()
                model.sleep.ignoresProgress = false
                UIApplication.shared.isIdleTimerDisabled = false
                model.sleep.setPlaying(model.audio.isPlaying)
            }
            savePlace(stoppedAt)
            nowPlaying.end()
            engine?.stop()
            if video.downloadID != nil { Task { await model.downloads.sync() } }
            if let session = video.liveSession { Task { await model.server.leave(session) } }
            if let stream = jellyfin {
                if stream.onDevice != nil { MKVServer.shared.close(stream.url) }
                Task { await model.jellyfin.reportStopped(stream, position: stoppedAt) }
            }
        }
    }

    private var reporting: some View {
        opened
        .task(id: jellyfin?.url) {
            // Jellyfin: report playback so Continue Watching and other devices stay current.
            guard let stream = jellyfin else { return }
            // The next episode can start with the switch already on.
            if model.sleep.ignoresProgress && heldPosition == nil { heldPosition = position }
            await model.jellyfin.reportStart(stream, position: heldPosition ?? position)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                // Keep reporting even when not saving: silence lets the server drop the session.
                await model.jellyfin.reportProgress(stream, position: heldPosition ?? position, paused: !isPlaying)
            }
        }
        .task(id: video.recordingID) {
            // Saved as you go, in case the app is closed from under the player.
            guard video.recordingID != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                savePlace(model.sleep.ignoresProgress ? heldPosition ?? video.position : position)
            }
        }
        .task(id: video.downloadID) {
            // Saved as you go, in case the app is closed from under the player.
            guard video.downloadID != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                if !model.sleep.ignoresProgress { savePlace(position) }
            }
        }
        .task(id: video.liveSession?.id) {
            // Keep the server's live session (and its tuner) while this player is open.
            guard let session = video.liveSession else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                do {
                    try await model.server.keepAlive(session)
                } catch let error as ServerError where error.status == 410 {
                    withAnimation { skipToast = "Live TV ended: \(error.message.components(separatedBy: ": ").last ?? error.message)" }
                    return
                } catch {}
            }
        }
    }

    private var following: some View {
        reporting
        .onChange(of: engine?.duration) { _, edge in
            // Live: the end of what the server has buffered is the live edge (Time Warp's range).
            if video.isLive, let edge, edge > 0 { liveEdge = max(edge, position) }
        }
        .onChange(of: engine?.currentTime) { _, time in
            guard let time, time > 0, abs(time - position) > 0.01 else { return }
            position = time
            if video.isLive { liveEdge = max(liveEdge, time) }
            if let segment = currentSegment, model.autoSkip.contains(segment.kind) { skip(segment) }
        }
        .onChange(of: model.sleep.ignoresProgress) { _, on in
            // Save where you are now, and hold it there.
            heldPosition = on ? position : nil
            guard on, let stream = jellyfin else { return }
            let at = position
            Task { await model.jellyfin.reportProgress(stream, position: at, paused: !isPlaying) }
        }
        .onChange(of: position) { _, new in
            // Scrubbing, ±10 s, chapters and Smart Skip all move `position`; follow them.
            if let engine, abs(new - engine.currentTime) > 1.5 { engine.seek(to: new) }
        }
    }

    private var screen: some View {
        following
        .onChange(of: isPlaying, initial: true) { _, playing in
            UIApplication.shared.isIdleTimerDisabled = playing
            model.sleep.setPlaying(playing)
        }
        .onChange(of: isPlaying) { _, playing in
            if playing { engine?.play(rate: speed) } else { engine?.pause() }
            scrobble(playing ? .start : .pause)
        }
        .onChange(of: speed) { _, rate in engine?.setRate(rate) }
        .onChange(of: model.sleep.expirations) { _, _ in
            isPlaying = false
            interruption = nil
        }
        .modifier(FadingControls(shown: $showsChrome, playing: isPlaying && sheet == nil && !isScrubbing))
        .task(id: isPlaying) {
            // The design's placeholder clock, for content without a stream.
            guard video.url == nil else { return }
            while isPlaying && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                tick()
            }
        }
    }

    // MARK: Locking and coming back

    private var returning: some View {
        screen
        .onChange(of: scenePhase) { old, phase in
            if old == .active { resumesOnReturn = engine?.isPaused == false }
            if phase == .background { wasAway = true }
            if phase == .active && wasAway {
                wasAway = false
                Task { await comeBack() }
            }
        }
        .onChange(of: engine?.failure) { _, failure in
            // The server may have given up on the stream while the screen was locked.
            guard failure != nil else { return }
            if let returnedAt, Date().timeIntervalSince(returnedAt) < 30 {
                self.returnedAt = nil
                return reopen()
            }
            handToServer()
        }
        // The other screen can't reach what this device makes.
        .onChange(of: engine?.isOnOtherScreen) { _, away in if away == true { handToServer() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { interrupted($0) }
    }

    /// AVPlayer stops for an interruption and doesn't start again, so carry on once it's over.
    private func interrupted(_ note: Notification) {
        func value(_ key: String) -> UInt? { note.userInfo?[key] as? UInt }
        // Off screen it's already stopped, and carries on when you come back.
        let offScreen = wasAway && !pip.isActive
        switch value(AVAudioSessionInterruptionTypeKey).flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
        case .began:
            guard isPlaying, !offScreen else { return }
            // Headphones gone: stay paused, don't carry on out loud.
            let unplugged = value(AVAudioSessionInterruptionReasonKey) == AVAudioSession.InterruptionReason.routeDisconnected.rawValue
            interruption = unplugged ? nil : .going
            isPlaying = false
        case .ended:
            guard interruption != nil else { return }
            if offScreen {
                interruption = .over
                return
            }
            interruption = nil
            let options = AVAudioSession.InterruptionOptions(rawValue: value(AVAudioSessionInterruptionOptionKey) ?? 0)
            guard scenePhase == .active || options.contains(.shouldResume) else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            isPlaying = true
            engine?.play(rate: speed)
        default: break
        }
    }

    private func comeBack() async {
        returnedAt = Date()
        if interruption == .over {
            interruption = nil
            resumesOnReturn = true
            isPlaying = true
        }
        // A channel's session ends after a couple of minutes without hearing from the player.
        if let session = video.liveSession, session.from == nil,
           let channel = model.liveChannels.first(where: { $0.key == video.channelKey }) {
            // The network can take a moment to return after unlocking.
            for _ in 0..<5 {
                do {
                    try await model.server.keepAlive(session)
                    break
                } catch let error as ServerError where error.status == 410 || error.status == 404 {
                    model.watchLive(channel)
                    return
                } catch {
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        guard resumesOnReturn, isPlaying, let engine else { return }
        if engine.failure != nil { return reopen() }
        engine.play(rate: speed)
        if video.isLive { await engine.player.startAtOnce() }
    }

    /// The file was being read on this device, and that won't do any more: the server takes over from here.
    private func handToServer() {
        guard let stream = jellyfin, stream.onDevice != nil else { return }
        restream(audio: stream.audioIndex, subtitle: stream.subtitleIndex)
    }

    /// The same video in a new player, from where it was.
    private func reopen() {
        guard let url = jellyfin?.url ?? video.url else { return }
        engine?.stop()
        let replacement = PlaybackEngine(url: url, start: video.isLive ? 0 : position, ahead: ahead)
        if let jellyfin { replacement.subtitleOnLoad = Self.subtitleWish(for: jellyfin) }
        engine = replacement
        if isPlaying { replacement.play(rate: speed) }
    }

    // MARK: Lock Screen & Control Center

    private var published: some View {
        returning
        .onChange(of: nowPlayingInfo, initial: true) { _, info in
            if let info { nowPlaying.update(info) }
        }
    }

    private var nowPlayingInfo: VideoNowPlaying.Info? {
        guard let engine else { return nil }
        let shown = model.showing(video)
        return .init(title: shown.title, subtitle: shown.subtitle, isLive: video.isLive, duration: duration,
                     position: position.rounded(.down), rate: engine.isPaused || !isPlaying ? 0 : speed)
    }

    private func takeRemoteControls() {
        // Asked of the player itself too: the system can stop it without `isPlaying` changing.
        let play: @MainActor () -> Void = { isPlaying = true; engine?.play(rate: speed) }
        let pause: @MainActor () -> Void = { isPlaying = false; engine?.pause() }
        let seek: @MainActor (TimeInterval) -> Void = { position = min(max($0, 0), video.isLive ? liveEdge : duration) }
        var channel: (@MainActor (Int) -> Void)?
        if video.channelKey != nil { channel = { changeChannel($0) } }
        nowPlaying.begin(isLive: video.isLive, actions: .init(
            play: play, pause: pause,
            toggle: { if isPlaying && engine?.isPaused == false { pause() } else { play() } },
            skip: { seek(position + $0) }, seek: seek, channel: channel))
        if let info = nowPlayingInfo { nowPlaying.update(info) }
    }

    private func savePlace(_ at: TimeInterval) {
        // With "don't save my place" on, a download keeps what it had.
        if let id = video.downloadID, !model.sleep.ignoresProgress { model.downloads.watched(id, to: at) }
        guard let id = video.recordingID else { return }
        RecordingPlaces.save(id, profile: model.activeProfile.key, name: model.profileName, position: at,
                             duration: duration, isGrowing: video.isGrowing)
    }

    /// The next or previous channel in the lineup. The new one opens in a new player.
    private func changeChannel(_ step: Int) {
        let channels = model.liveChannels
        guard let key = video.channelKey,
              let index = channels.firstIndex(where: { $0.key == key }), channels.count > 1 else { return }
        let next = channels[(index + step + channels.count) % channels.count]
        model.watchLive(next)
        if model.tuningChannel == next.name { withAnimation { skipToast = "Tuning \(next.name)…" } }
    }

    /// Tells Trakt (when signed in) what's playing: movies and episodes with known ids.
    private func scrobble(_ action: TraktScrobbleAction) {
        guard !model.sleep.ignoresProgress, !video.isLive, video.url != nil, let item = video.identity?.traktItem else { return }
        let progress = duration > 1 ? position / duration : 0
        Task { await model.trakt.scrobble(action, item: item, progress: progress) }
    }

    private func tick() {
        if video.isLive {
            let wasAtLive = position >= liveEdge - 1
            liveEdge = min(liveEdge + 1, duration)
            position = wasAtLive ? liveEdge : min(position + speed, liveEdge)
        } else {
            position = min(position + speed, duration)
            if let segment = currentSegment, model.autoSkip.contains(segment.kind) {
                skip(segment)
            }
        }
    }

    // MARK: Derived state

    private var fraction: Double { position / duration }
    private var behindLive: TimeInterval { max(0, liveEdge - position) }
    // MARK: Up Next (Jellyfin episodes)

    @State private var startedNext = false
    /// Seconds left in what's on: the file, or the live programme.
    private var untilEnd: TimeInterval {
        guard video.isLive else { return duration - position }
        let stop = model.liveChannels.first { $0.key == video.channelKey }?.now?.stop
        return max(60, stop?.timeIntervalSinceNow ?? 3600)
    }
    /// Where you were when you last touched the player or set the sleep timer.

    @State private var keptWatching = false
    @State private var countdown = 10

    /// Over the closing credits (or the last 30 seconds) of an episode with a next one.
    private var showsUpNextCard: Bool {
        guard video.upNextID != nil, !keptWatching, duration > 60, position > 1 else { return false }
        return duration - position <= 10
    }

    @ViewBuilder private var jumpBackButton: some View {
        if video.followsChannel {
            Button { model.jumpBack(video) } label: {
                Label("Jump Back to Live", systemImage: "arrow.uturn.backward")
                    .font(.zed(13, .semibold)).padding(.horizontal, 6)
            }
            .buttonStyle(.glass)
            .padding(.top, 64).padding(.trailing, 16)
        }
    }

    @ViewBuilder private var upNextOverlay: some View {
        if showsUpNextCard {
            UpNextCard(title: video.upNext ?? "Next episode", artwork: video.upNextArtwork, countdown: countdown,
                       onPlay: playNext, onDismiss: { keptWatching = true })
                .padding(24)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    /// Counts down on its own clock, so a stream that ends early can't leave it stuck.
    private func runCountdown() async {
        countdown = 10
        guard showsUpNextCard, isPlaying, model.sleep.mode != .endOfEpisode else { return }
        while countdown > 0 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            countdown -= 1
        }
        playNext()
    }

    /// The end: the next episode, or back out.
    private func finish() {
        guard !video.isLive, !video.isGrowing else { return }
        if model.sleep.mode == .endOfEpisode {
            isPlaying = false
            model.sleep.expire()
        } else if video.followsChannel {
            model.jumpBack(video)
        } else if video.upNextID != nil {
            playNext()
        } else {
            dismiss()
        }
    }

    private func playNext() {
        guard let id = video.upNextID, !startedNext else { return }
        startedNext = true
        model.playJellyfinNext(id)
    }

    // MARK: Audio & subtitles (Jellyfin)

    private func chooseAudio(_ track: JellyfinMediaStream) {
        guard let stream = jellyfin, track.index != stream.audioIndex else { return }
        if let own = stream.onDevice, let engine, engine.audioOptions.count == own.audio.count,
           let ordinal = own.audio.firstIndex(of: track.index) {
            engine.selectAudio(ordinal)
            jellyfin?.audioIndex = track.index
            return
        }
        // A file playing as is carries all its audio tracks: AVPlayer switches in place.
        if stream.onDevice == nil, stream.method != .transcode, let engine, engine.audioOptions.count == stream.audioTracks.count,
           let ordinal = stream.audioTracks.firstIndex(of: track) {
            engine.selectAudio(ordinal)
            jellyfin?.audioIndex = track.index
            return
        }
        // A converted stream has only the audio it was asked for.
        restream(audio: track.index, subtitle: stream.subtitleIndex)
    }

    private func chooseSubtitle(_ track: JellyfinMediaStream?) {
        guard let stream = jellyfin, track?.index != stream.subtitleIndex else { return }
        if let track {
            if stream.switchesLocally(subtitle: track), let engine, engine.selectSubtitle(Self.target(track, in: stream)) {
                jellyfin?.subtitleIndex = track.index
                return
            }
        } else if let engine, stream.subtitleTrack?.deliveryMethod != "Encode" {
            // Off, unless the current subtitles are burned into the picture.
            engine.selectSubtitle(nil)
            jellyfin?.subtitleIndex = nil
            return
        }
        restream(audio: stream.audioIndex, subtitle: track?.index)
    }

    /// Where `track` sits among the subtitle renditions of the stream's master playlist.
    private static func target(_ track: JellyfinMediaStream, in stream: JellyfinStream) -> PlaybackEngine.SubtitleTarget {
        if let own = stream.onDevice {
            // Its names are its own, so go by place.
            return .init(title: "", language: track.language, ordinal: own.subtitles.firstIndex(of: track.index) ?? -1, count: own.subtitles.count)
        }
        let renditions = stream.subtitleTracks.filter { $0.deliveryMethod == "Hls" }
        return .init(title: track.displayTitle ?? track.name, language: track.language,
                     ordinal: renditions.firstIndex(of: track) ?? -1, count: renditions.count)
    }

    /// Shows the subtitles Jellyfin chose for this stream (off when none, or burned in).
    private static func subtitleWish(for stream: JellyfinStream) -> PlaybackEngine.SubtitleWish {
        guard let track = stream.subtitleTrack, stream.switchesLocally(subtitle: track) else { return .off }
        return .track(target(track, in: stream))
    }

    /// Asks Jellyfin for the same video with other tracks and continues from here.
    private func restream(audio: Int?, subtitle: Int?) {
        guard let stream = jellyfin, !switchingTracks else { return }
        switchingTracks = true
        let resumeAt = position
        Task {
            defer { switchingTracks = false }
            do {
                let next = try await model.jellyfin.restream(stream, audioIndex: audio, subtitleIndex: subtitle, position: resumeAt)
                engine?.stop()
                if stream.onDevice != nil { MKVServer.shared.close(stream.url) }
                let replacement = PlaybackEngine(url: next.url, start: position, ahead: ahead)
                replacement.subtitleOnLoad = Self.subtitleWish(for: next)
                engine = replacement
                jellyfin = next
                if isPlaying { replacement.play(rate: speed) }
            } catch {
                withAnimation { skipToast = "Couldn't switch tracks: \(error.localizedDescription)" }
                try? await Task.sleep(for: .seconds(3))
                withAnimation { skipToast = nil }
            }
        }
    }

    /// A server live session can rewind to when it was tuned, not to the programme's start.
    private var startNoun: String { video.liveSession == nil ? "Program start" : "Tuned in" }
    private var startVerb: String { video.liveSession == nil ? "Restart from" : "Back to" }

    /// HLS plays a few segments behind the live edge, so real streams get more slack.
    private var isWarping: Bool { video.isLive && behindLive > (engine == nil ? 2 : 15) }
    /// Sooner than the Time Warp badge, so a single 10-second skip back lights the button.
    private var canJumpToLive: Bool { video.isLive && behindLive > (engine == nil ? 2 : 8) }
    private var currentSegment: SkipSegment? { video.segments.first { $0.contains(fraction) } }

    private func skip(_ segment: SkipSegment) {
        position = min(segment.end * duration, duration)
        withAnimation { skipToast = "Skipped \(segment.kind.rawValue.lowercased())" }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { skipToast = nil }
        }
    }

    /// "8:00" + minutes → "8:47".
    private func wallClock(_ offset: TimeInterval) -> String {
        let parts = (video.programmeStart ?? "8:00").split(separator: ":").compactMap { Int($0) }
        let startMinutes = (parts.first ?? 8) * 60 + (parts.count > 1 ? parts[1] : 0)
        let total = startMinutes + Int(offset / 60)
        return String(format: "%d:%02d", (total / 60 - 1) % 12 + 1, total % 60)
    }

    // MARK: Portrait

    private var portrait: some View {
        VStack(spacing: 0) {
            surface(fullBleed: false)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .top) {
                    HStack {
                        GlassCircleButton(systemImage: "chevron.down", label: "Close") { dismiss() }
                        Spacer()
                        GlassEffectContainer {
                            HStack(spacing: 9) {
                                statusButton(height: 38)
                                if pip.isSupported && engine != nil {
                                    GlassCircleButton(systemImage: "pip.enter", label: "Picture in Picture") { pip.toggle() }
                                }
                                GlassCircleButton(systemImage: "airplayvideo", label: "AirPlay") { sheet = .airplay }
                                moreMenu
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .opacity(showsChrome ? 1 : 0)
                    .allowsHitTesting(showsChrome)
                }
                .overlay(alignment: .bottomTrailing) { skipButton.padding(12) }
                .overlay(alignment: .top) { commercialBanner.padding(.top, 60) }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        if video.isLive { LiveBadge() }
                        if isWarping { warpPill(compact: true) }
                    }
                    .padding(.bottom, video.isLive ? 10 : 0)
                    Text(model.showing(video).title).font(.zTitle).tracking(-0.5).foregroundStyle(.white)
                    Text(model.showing(video).subtitle).font(.zed(14)).foregroundStyle(.white.opacity(0.5)).padding(.top, 4)

                    timeline.padding(.top, 24)

                    HStack(spacing: 40) {
                        leadingTransport(large: false)
                        playPauseButton(size: 52)
                        trailingTransport(large: false)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)

                    GlassEffectContainer(spacing: 10) {
                        HStack(spacing: 10) {
                            pill { Button { sheet = .subtitles } label: { Text("Audio & Subtitles").font(.zed(13.5, .semibold)).frame(maxWidth: .infinity) } }
                            pill { speedMenuLabel.frame(width: 40) }
                            pill { sleepLabel.frame(width: 40) }
                        }
                    }
                    .padding(.top, 30)

                    if isCooking { cookingBar.padding(.top, 12) }
                    if video.isLive { liveActions.padding(.top, 12) }
                    if !video.segments.isEmpty { autoSkipMenu.padding(.top, 12) }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 24)
            }
        }
        .overlay(alignment: .bottom) { toast }
    }

    // MARK: Landscape

    private var landscape: some View {
        ZStack {
            surface(fullBleed: true)
                .ignoresSafeArea()

            if showsChrome {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    VStack(spacing: 18) {
                        if isWarping { warpPill(compact: false) }
                        HStack(spacing: 56) {
                            leadingTransport(large: true)
                            playPauseButton(size: 56)
                            trailingTransport(large: true)
                        }
                    }
                    Spacer()
                    HStack(alignment: .bottom) {
                        Spacer()
                        if !showsUpNextCard, let currentSegment, currentSegment.kind != .commercial {
                            skipButton
                        }
                    }
                    .padding(.bottom, 18)
                    bottomControls
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 24)
                .background {
                    VStack {
                        LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 120)
                        Spacer()
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).frame(height: 180)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .top) { commercialBanner.padding(.top, 24) }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) { toast }
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            HStack(spacing: 16) {
                GlassCircleButton(systemImage: "chevron.left", size: 44, label: "Close") { dismiss() }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Text(model.showing(video).title).font(.zed(20, .bold)).tracking(-0.4)
                        if video.isLive { LiveBadge(compact: true) }
                    }
                    Text(model.showing(video).subtitle).font(.zed(13)).foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer()
            GlassEffectContainer {
                HStack(spacing: 10) {
                    statusButton(height: 44)
                    if pip.isSupported && engine != nil {
                        GlassCircleButton(systemImage: "pip.enter", size: 44, label: "Picture in Picture") { pip.toggle() }
                    }
                    GlassCircleButton(systemImage: "airplayvideo", size: 44, label: "AirPlay") { sheet = .airplay }
                    if video.isLive && UIDevice.current.userInterfaceIdiom != .phone {
                        GlassCircleButton(systemImage: "rectangle.split.2x2", size: 44, label: "Multiview") {
                            dismiss()
                            model.showsMultiview = true
                        }
                    }
                    moreMenu
                }
            }
        }
        .foregroundStyle(.white)
    }

    private var bottomControls: some View {
        VStack(spacing: 12) {
            if isCooking { cookingBar }
            timeline
            HStack {
                Spacer()
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        pill { Button { sheet = .subtitles } label: { Text("Audio & Subtitles").font(.zed(13.5, .semibold)).padding(.horizontal, 10) } }
                        if video.isLive {
                            pill { Button { position = 0 } label: { Label("\(startVerb) \(wallClock(0))", systemImage: "backward.end").font(.zed(13.5, .bold)).padding(.horizontal, 10) } }
                                .foregroundStyle(Palette.Zedtel.goldLight)
                            pill { recordButton.padding(.horizontal, 10) }
                        } else {
                            if video.url == nil {
                                pill { Button { sheet = .chapters } label: { Text("Chapters").font(.zed(13.5, .semibold)).padding(.horizontal, 10) } }
                            }
                            if !video.segments.isEmpty { pill { autoSkipMenu.padding(.horizontal, 10) } }
                        }
                        pill { speedMenuLabel.padding(.horizontal, 4) }
                        pill { sleepLabel.padding(.horizontal, 4) }
                    }
                }
                Spacer()
            }
        }
    }

    // MARK: Cooking show mode

    /// Pin where you are, or tap a pin to go back to it.
    private var cookingBar: some View {
        HStack(spacing: 10) {
            pill {
                Button { pins.add(position) } label: {
                    Label("Pin \(pins.times.count)/\(CookingPins.limit)", systemImage: "pin.fill")
                        .font(.zed(13.5, .bold)).monospacedDigit().padding(.horizontal, 6)
                        .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(pins.isFull)
                .opacity(pins.isFull ? 0.4 : 1)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pins.times, id: \.self) { time in
                        pill {
                            Button { rewind(to: time) } label: {
                                Text(time.clock).font(.zed(13.5, .semibold)).monospacedDigit().padding(.horizontal, 6)
                                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Go back to \(time.clock)")
                        }
                    }
                }
            }
        }
    }

    private func rewind(to time: TimeInterval) {
        position = time
        isPlaying = true
    }

    // MARK: Timeline

    @ViewBuilder private var timeline: some View {
        if video.isLive {
            VStack(spacing: 10) {
                HStack {
                    Label("\(startNoun) · \(wallClock(0))", systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(Palette.Zedtel.goldLight)
                    Spacer()
                    HStack(spacing: 6) {
                        Circle().fill(Palette.live).frame(width: 7, height: 7)
                        Text("Live edge · \(wallClock(liveEdge))")
                    }
                    .foregroundStyle(.white.opacity(0.75))
                }
                .font(.zed(12, .semibold))
                Scrubber(
                    value: Binding(get: { liveEdge > 0 ? position / liveEdge : 1 }, set: { position = $0 * liveEdge }),
                    tint: Palette.Zedtel.goldLight,
                    track: Palette.Zedtel.gold.opacity(0.45),
                    liveEdge: true,
                    onScrubbing: { isScrubbing = $0 },
                    onCommit: { jump(to: $0 * liveEdge) }
                )
                .accessibilityLabel("Time Warp position")
                .accessibilityValue(isWarping ? "\(behindLive.clock) behind live" : "Live")
                HStack {
                    Text("\(wallClock(position)) · \(Int(position / 60)) min in")
                    Spacer()
                    Text(isWarping ? "−\(behindLive.clock) to live" : "LIVE")
                }
                .font(.zed(13)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
            }
        } else {
            VStack(spacing: 8) {
                Scrubber(
                    value: Binding(get: { fraction }, set: { position = $0 * duration }),
                    marks: video.chapterMarks,
                    segments: video.segments,
                    tint: Palette.Zedtel.tealBright,
                    trickplay: video.trickplay,
                    duration: duration,
                    onScrubbing: { isScrubbing = $0 },
                    onCommit: { jump(to: $0 * duration) }
                )
                .accessibilityLabel("Playback position")
                .accessibilityValue(position.clock)
                if !video.segments.isEmpty {
                    HStack(spacing: 18) {
                        legend(Color.tile(hue: 200, brightness: 0.8), "Intro / Outro")
                        legend(Palette.Zedtel.gold, "Commercial")
                        Spacer()
                        Text(model.autoSkip.isEmpty ? "Auto-skip off" : "Auto-skip enabled").foregroundStyle(.white.opacity(0.4))
                    }
                    .font(.zed(11.5)).foregroundStyle(.white.opacity(0.55))
                }
                HStack {
                    Text(position.clock)
                    Spacer()
                    Text("-" + (duration - position).clock)
                }
                .font(.zCaption).monospacedDigit().foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private func legend(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 6)
            Text(label)
        }
    }

    // MARK: Smart Skip

    @ViewBuilder private var skipButton: some View {
        if let segment = currentSegment, segment.kind != .commercial {
            Button { skip(segment) } label: {
                Label(segment.kind == .intro ? "Skip Intro" : "Skip Credits", systemImage: "forward.fill")
                    .labelStyle(TrailingIconLabelStyle())
                    .font(.zed(15, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 48)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    @ViewBuilder private var commercialBanner: some View {
        if let segment = currentSegment, segment.kind == .commercial {
            let remaining = (segment.end - fraction) * duration
            HStack(spacing: 12) {
                Label("Commercial break detected · \(remaining.clock)", systemImage: "tv")
                    .font(.zed(13.5, .semibold))
                    .foregroundStyle(Palette.Zedtel.goldLight)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Button { skip(segment) } label: {
                    Text("Skip Ads").font(.zed(13.5, .bold)).foregroundStyle(Color(hex: 0x071814))
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 18).padding(.trailing, 6)
            .frame(height: 48)
            .background(Palette.Zedtel.gold.opacity(0.3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var autoSkipMenu: some View {
        Menu {
            ForEach(SkipSegment.Kind.allCases, id: \.self) { kind in
                Toggle(kind.rawValue, isOn: Binding(
                    get: { model.autoSkip.contains(kind) },
                    set: { on in if on { model.autoSkip.insert(kind) } else { model.autoSkip.remove(kind) } }
                ))
            }
        } label: {
            Text(model.autoSkip.isEmpty ? "Auto-skip: Off" : "Auto-skip: " + SkipSegment.Kind.allCases.filter { model.autoSkip.contains($0) }.map(\.rawValue).joined(separator: " · "))
                .font(.zed(13, .semibold))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder private var toast: some View {
        if let skipToast {
            Text(skipToast)
                .font(.zed(13, .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .glassEffect(.regular, in: Capsule())
                .padding(.bottom, 40)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Time Warp

    private func warpPill(compact: Bool) -> some View {
        Label("TIME WARP · −\(behindLive.clock) from live", systemImage: "clock.arrow.circlepath")
            .font(.zed(compact ? 11 : 14, .bold))
            .foregroundStyle(Palette.Zedtel.goldLight)
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, compact ? 4 : 9)
            .background(Palette.Zedtel.gold.opacity(0.28), in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.Zedtel.goldLight.opacity(0.5), lineWidth: 1))
    }

    private var liveActions: some View {
        HStack(spacing: 10) {
            Button { position = 0 } label: {
                Label("\(startVerb) \(wallClock(0))", systemImage: "backward.end")
                    .font(.zed(13.5, .bold))
                    .foregroundStyle(Palette.Zedtel.goldLight)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(Palette.Zedtel.gold.opacity(0.25), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.Zedtel.goldLight.opacity(0.45), lineWidth: 1))
            }
            .buttonStyle(.plain)
            recordButton
                .frame(height: 44)
                .padding(.horizontal, 16)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }

    private var recordButton: some View {
        let on = model.isRecording(video)
        return Button { model.toggleRecording(video) } label: {
            HStack(spacing: 7) {
                Circle().fill(Palette.live).frame(width: 9, height: 9)
                Text(on ? "Recording" : "Record").font(.zed(13.5, .semibold))
            }
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .disabled(!model.canRecord(video))
    }

    @ViewBuilder private func leadingTransport(large: Bool) -> some View {
        if video.isLive {
            transportCaption(systemImage: "backward.end.fill", caption: "Start over", large: large) {
                Task { if await !model.startOver(video) { position = 0 } }
            }
        }
    }

    @ViewBuilder private func trailingTransport(large: Bool) -> some View {
        if video.isLive {
            transportCaption(systemImage: "forward.end.fill", caption: "Jump to live", large: large) { position = liveEdge }
                .opacity(canJumpToLive ? 1 : 0.4)
                .disabled(!canJumpToLive)
        }
    }

    private func transportCaption(systemImage: String, caption: String, large: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: large ? 22 : 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: large ? 58 : 50, height: large ? 58 : 50)
                    .glassEffect(.regular.interactive(), in: .circle)
                Text(caption).font(.zed(11)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .buttonStyle(.plain)
    }

    /// The time and battery; tapping them lists every battery iOS tells apps about.
    private func statusButton(height: CGFloat) -> some View {
        Button { sheet = .batteries } label: {
            PlayerStatus()
                .padding(.horizontal, 12)
                .frame(height: height)
                .contentShape(Capsule())
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private func playPauseButton(size: CGFloat) -> some View {
        Button { isPlaying.toggle() } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.32, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }

    private func pill<Content: View>(@ViewBuilder _ label: () -> Content) -> some View {
        label()
            .foregroundStyle(.white)
            .frame(height: 46)
            .padding(.horizontal, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var speedMenuLabel: some View {
        Menu {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                Button { speed = value } label: {
                    if value == speed { Label(speedText(value), systemImage: "checkmark") } else { Text(speedText(value)) }
                }
            }
        } label: {
            Text(speedText(speed)).font(.zed(13, .bold)).foregroundStyle(.white)
                .frame(minWidth: 44, minHeight: 46).contentShape(Rectangle())
        }
        .accessibilityLabel("Playback speed")
    }

    private var sleepLabel: some View {
        Button { sheet = .sleep } label: {
            Image(systemName: model.sleep.isActive || model.sleep.ignoresProgress ? "moon.zzz.fill" : "moon.zzz")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(model.sleep.isActive ? Palette.Zedtel.goldLight : .white)
                .frame(minWidth: 44, minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sleep Mode")
    }

    private var moreMenu: some View {
        Menu {
            Button { sheet = .sleep } label: { Label("Sleep Mode", systemImage: "moon.zzz") }
            Button { sheet = .subtitles } label: { Label("Audio & Subtitles", systemImage: "captions.bubble") }
            if video.isLive {
                Button {
                    Task { if await !model.startOver(video) { position = 0 } }
                } label: { Label("Time Warp to Start", systemImage: "backward.end") }
                Button { model.toggleRecording(video) } label: { Label(model.isRecording(video) ? "Stop Recording" : "Record", systemImage: "record.circle") }
                    .disabled(!model.canRecord(video))
            } else if !video.chapters.isEmpty {
                Button { sheet = .chapters } label: { Label("Chapters", systemImage: "list.bullet") }
            }
            if !video.isLive {
                Toggle(isOn: $isCooking) { Label("Cooking Show Mode", systemImage: "frying.pan") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel("More")
    }

    private func speedText(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))×" : String(format: "%g×", value)
    }
}

/// Hides the player's controls five seconds after the last touch.
private struct FadingControls: ViewModifier {
    @Binding var shown: Bool
    var playing: Bool
    @State private var lastTouch = Date()

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in lastTouch = Date() }
                .onEnded { _ in lastTouch = Date() })
            .task(id: [shown, playing]) {
                guard shown, playing else { return }
                lastTouch = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    if Date().timeIntervalSince(lastTouch) >= 5 {
                        withAnimation(.easeInOut(duration: 0.4)) { shown = false }
                        return
                    }
                }
            }
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 9) {
            configuration.title
            configuration.icon
        }
    }
}

/// Timeline with chapter ticks, Smart Skip segments and an optional live-edge tick. Dragging
/// moves from where you are (the picture follows), slower the further the finger slides up,
/// with the frame under it when the server has trickplay images.
struct Scrubber: View {
    @Binding var value: Double
    var marks: [Double] = []
    var segments: [SkipSegment] = []
    var tint: Color
    var track: Color = .white.opacity(0.2)
    var liveEdge = false
    var trickplay: Trickplay? = nil
    var duration: TimeInterval = 0
    /// A finger is on the timeline, moving or not.
    var onScrubbing: (Bool) -> Void = { _ in }
    /// The finger lifted somewhere else than where it started.
    var onCommit: (Double) -> Void = { _ in }

    @State private var scrubbed: Double?
    @State private var scrubStart = 0.0
    /// Goes back to false when a drag ends, and also when the system takes it over.
    @GestureState private var touching = false
    @State private var lastX: CGFloat = 0
    @State private var rate = 1.0

    private var shown: Double { min(max(scrubbed ?? value, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let thickness: CGFloat = scrubbed == nil ? 5 : 9
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Rectangle().fill(tint).frame(width: width * shown)
                ForEach(segments, id: \.self) { segment in
                    Rectangle()
                        .fill(segment.kind == .commercial ? Palette.Zedtel.gold : Color.tile(hue: 200, brightness: 0.8))
                        .frame(width: width * (segment.end - segment.start))
                        .offset(x: width * segment.start)
                }
                ForEach(marks, id: \.self) { mark in
                    Rectangle().fill(.black.opacity(0.5)).frame(width: 2).offset(x: width * mark)
                }
                if liveEdge { Rectangle().fill(Palette.live).frame(width: 3).offset(x: width - 3) }
            }
            .frame(height: thickness)
            .clipShape(Capsule())
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, touching, _ in touching = true }
                    .onChanged { drag in
                        let start = scrubbed ?? shown
                        if scrubbed == nil {
                            lastX = drag.startLocation.x
                            scrubStart = start
                            onScrubbing(true)
                        }
                        let up = -drag.translation.height
                        rate = up < 60 ? 1 : up < 130 ? 0.5 : up < 210 ? 0.25 : 0.1
                        let next = min(max(start + Double((drag.location.x - lastX) / width) * rate, 0), 1)
                        lastX = drag.location.x
                        scrubbed = next
                        value = next
                    }
                    .onEnded { _ in finish() }
            )
            .onChange(of: touching) { _, on in if !on { finish() } }
            .onDisappear { finish() }
            .overlay(alignment: .topLeading) {
                if let scrubbed { preview(at: scrubbed, width: width).allowsHitTesting(false) }
            }
        }
        .frame(height: 30)
        .animation(.easeOut(duration: 0.15), value: scrubbed == nil)
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            value = min(max(value + (direction == .increment ? 0.02 : -0.02), 0), 1)
        }
    }

    private func finish() {
        guard let end = scrubbed else { return }
        scrubbed = nil
        if end != scrubStart { onCommit(end) }
        onScrubbing(false)
    }

    private func preview(at fraction: Double, width: CGFloat) -> some View {
        let cardWidth: CGFloat = 220
        let x = min(max(width * fraction - cardWidth / 2, 0), max(width - cardWidth, 0))
        let tile = duration > 0 ? trickplay?.tile(at: fraction * duration) : nil
        let height = tile == nil ? 0 : cardWidth * CGFloat(trickplay?.height ?? 9) / CGFloat(max(trickplay?.width ?? 16, 1))
        return ZStack(alignment: .topLeading) {
            if let trickplay, let tile {
                TrickplayPreview(trickplay: trickplay, tile: tile, width: cardWidth, time: fraction * duration)
                    .offset(x: x, y: -(height + 34))
            }
            VStack(spacing: 2) {
                Text(rate == 1 ? "Hi-Speed Scrubbing" : rate == 0.5 ? "Half-Speed Scrubbing" : rate == 0.25 ? "Quarter-Speed Scrubbing" : "Fine Scrubbing")
                    .font(.zed(14, .semibold))
                Text("Slide your finger up to adjust the scrubbing rate.").font(.zed(12)).opacity(0.7)
            }
            .foregroundStyle(.white).shadow(radius: 4)
            .frame(width: width)
            .offset(y: -(height + 84))
        }
        .frame(width: width, alignment: .topLeading)
    }
}

/// One still cut from a trickplay tile sheet, with its time.
struct TrickplayPreview: View {
    var trickplay: Trickplay
    var tile: Trickplay.Tile
    var width: CGFloat
    var time: TimeInterval
    var showsTime = true

    // Not private: the swipe overlay, in another file, makes one of these.
    @State var loaded: (url: URL, image: UIImage)?

    var body: some View {
        let height = width * CGFloat(trickplay.height) / CGFloat(max(trickplay.width, 1))
        Group {
            if let sheet = ArtworkCache.shared.remembered(tile.sheet) ?? (loaded?.url == tile.sheet ? loaded?.image : nil) {
                Image(uiImage: sheet).resizable()
                    .frame(width: width * CGFloat(trickplay.columns), height: height * CGFloat(trickplay.rows))
                    .offset(x: -width * CGFloat(tile.column), y: -height * CGFloat(tile.row))
                    .frame(width: width, height: height, alignment: .topLeading)
            } else {
                Color.black.opacity(0.6)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: tile.sheet) {
            let url = tile.sheet
            // Not cancelled when the drag moves on: a sheet passed over is often wanted again.
            // Full size (a sheet is 3200 pixels wide), or the stills come out blurred.
            let load = Task { await ArtworkCache.shared.image(for: url, maxPixels: 4096) }
            if let image = await load.value { loaded = (url, image) }
        }
        .overlay(alignment: .bottom) {
            if showsTime {
                Text(time.clock)
                    .font(.zed(12, .semibold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(6)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
    }
}

private struct UpNextCard: View {
    var title: String
    var artwork: URL?
    var countdown: Int
    var onPlay: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RemoteArtwork(url: artwork, cornerRadius: 10).frame(width: 300, height: 169)
            Eyebrow(text: "Next episode in \(countdown)s", color: .white.opacity(0.6), size: 10)
            Text(title).font(.zed(15, .semibold)).lineLimit(2).foregroundStyle(.white)
            HStack(spacing: 10) {
                button("Play Next", foreground: .black, background: .white, action: onPlay)
                button("Watch Credits", foreground: .white, background: .white.opacity(0.18), action: onDismiss)
            }
        }
        .padding(14)
        .frame(width: 328)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func button(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.zed(14, .semibold)).foregroundStyle(foreground)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
