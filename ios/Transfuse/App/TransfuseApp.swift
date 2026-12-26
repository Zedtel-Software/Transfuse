import AVFoundation
import SwiftUI

@main
struct TransfuseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        #if DEBUG
        DebugLaunch.configure(model)
        #endif
        _model = State(initialValue: model)
        // Play recordings' sound with the silent switch on, and keep audio going in the background.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            content
                .environment(model)
                .tint(Palette.accent)
                .task(id: model.server.route) { await model.server.watch() }
                .task {
                    for await _ in NetworkPath.routeChanges() { await model.server.networkChanged() }
                }
                .task { await model.server.keepGuideFresh() }
                .task(id: model.jellyfin.baseURL) { await model.jellyfin.refresh() }
                .task {
                    for await expensive in NetworkPath.expensiveUpdates() { model.jellyfin.onExpensiveNetwork = expensive }
                }
                .task(id: model.sleep.endsAt) { await model.enforceSleepTimer() }
                .task(id: model.calibre.baseURL) { await model.calibre.refresh() }
                .task { await model.push.resume() }
                .task(id: PushSync(token: model.push.deviceToken, on: model.push.isOn, events: model.push.chosenEvents,
                                   profile: model.profileName, connected: model.server.isConnected)) {
                    await model.server.syncPush(token: model.push.deviceToken, on: model.push.isOn,
                                                events: model.push.chosenEvents, profile: model.profileName)
                }
                .onChange(of: model.push.opened) { _, opened in
                    if let opened { model.openNotification(opened) }
                }
        }
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if let screen = DebugLaunch.screen {
            DebugScreenView(name: screen)
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }
}

/// What the server needs to know about this device's notifications.
private struct PushSync: Equatable {
    var token: String?
    var on: Bool
    var events: Set<String>
    var profile: String
    var connected: Bool
}
