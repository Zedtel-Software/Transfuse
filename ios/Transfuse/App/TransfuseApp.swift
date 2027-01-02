import AVFoundation
import SwiftUI

@main
struct TransfuseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // Play recordings' sound with the silent switch on, and keep audio going in the background.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // A call ringing in a banner doesn't stop what's playing; answering it does.
        try? AVAudioSession.sharedInstance().setPrefersNoInterruptionsFromSystemAlerts(true)
    }

    var body: some Scene {
        scene.backgroundTask(.appRefresh(EpisodeAlerts.task)) { await checkForEpisodes() }
    }

    @MainActor private func checkForEpisodes() async {
        EpisodeAlerts.schedule()
        await model.podcasts.refresh()
        await model.pinepods.sync(model.podcasts)
        await model.announceNewEpisodes()
    }

    private var scene: some Scene {
        WindowGroup {
            content
                .modifier(DiffuseSetup())
                .environment(model)
                .tint(Palette.accent)
                .task(id: model.server.route) { await model.server.watch() }
                .task {
                    for await _ in NetworkPath.routeChanges() { await model.server.networkChanged() }
                }
                .task { await model.server.keepGuideFresh() }
                .task(id: model.fromDiffuse) { if !model.fromDiffuse { await model.iptv.keepFresh() } }
                .task {
                    await model.pinepods.sync(model.podcasts)
                    await model.podcasts.refresh()
                    await model.announceNewEpisodes()
                }
                .task(id: model.audio.currentPodcast?.id) {
                    guard let episode = model.audio.currentPodcast else { return }
                    let found = await model.pinepods.segments(for: episode)
                    if model.audio.currentPodcast?.id == episode.id { model.audio.found = found }
                }
                // Progress made on other devices shows up when you come back to the app.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task {
                            await model.jellyfin.refresh()
                            await model.downloads.sync()
                        }
                        Task {
                            await model.pinepods.sync(model.podcasts)
                            await model.announceNewEpisodes()
                        }
                    }
                }
                .task(id: model.jellyfin.baseURL) {
                    model.downloads.jellyfin = model.jellyfin
                    await model.jellyfin.refresh()
                    await model.downloads.sync()
                }
                .task {
                    for await expensive in NetworkPath.expensiveUpdates() { model.jellyfin.onExpensiveNetwork = expensive }
                }
                .modifier(SleepAndSources(model: model))
                .task(id: model.calibre.baseURL) { await model.calibre.refresh() }
                .task { await model.push.resume() }
                .task(id: PushSync(token: model.push.deviceToken, on: model.push.isOn, events: model.push.chosenEvents,
                                   profile: model.activeProfile.serverName ?? model.profileName, connected: model.server.isConnected,
                                   server: model.server.baseURL)) {
                    await model.server.syncPush(token: model.push.deviceToken, on: model.push.isOn,
                                                events: model.push.chosenEvents, profile: model.activeProfile.serverName ?? model.profileName)
                }
                .onChange(of: model.push.opened) { _, opened in
                    if let opened { model.openNotification(opened) }
                }
        }
    }

    @ViewBuilder private var content: some View {
        RootView()
    }
}

/// What the server needs to know about this device's notifications.
private struct PushSync: Equatable {
    var token: String?
    var on: Bool
    var events: Set<String>
    var profile: String
    var connected: Bool
    var server: URL?
}

/// The sleep timer and the shared sources, kept out of the long chain above.
private struct SleepAndSources: ViewModifier {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { model.watchSleepTimer() }
            .task(id: model.server.isConnected) {
                // A moment's drop isn't Diffuse being down.
                if model.fromDiffuse && !model.server.isConnected {
                    try? await Task.sleep(for: .seconds(15))
                    if Task.isCancelled { return }
                }
                await model.resolveSources()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.resolveSources() } }
            }
            .onChange(of: model.audio.isPlaying) { _, playing in
                if model.playingVideo == nil { model.sleep.setPlaying(playing) }
            }
    }
}
