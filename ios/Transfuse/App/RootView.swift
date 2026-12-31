import SwiftUI

/// Home · Library · Live · Audio · Books · Search.
/// iPhone: floating Liquid Glass tab bar (Books lives under Library to keep five slots).
/// iPad: adaptable sidebar with the Transfuse by Zedtel lockup and the profile.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var model = model

        Group {
            if model.isKidsMode {
                KidsHomeView()
            } else {
                tabs
            }
        }
        .preferredColorScheme(ThemeSettings.shared.matchSystemAppearance ? nil : .dark)
        .fullScreenCover(isPresented: Binding(get: { model.playingVideo != nil }, set: { if !$0 { model.playingVideo = nil } })) {
            if let video = model.playingVideo { PlayerView(video: video).id(video.id) }
        }
        .sheet(isPresented: $model.showsAudioPlayer) {
            AudioNowPlayingView()
        }
        .sheet(isPresented: $model.showsPodcastPlayer) {
            PodcastPlayerView()
        }
        .fullScreenCover(item: $model.openBook) { book in
            ShelfReaderView(book: book)
        }
        .fullScreenCover(isPresented: $model.showsMultiview) {
            MultiviewView()
        }
        .fullScreenCover(isPresented: $model.showsRemote) {
            RemoteView()
        }
        .sheet(isPresented: $model.showsSettings) {
            SettingsView()
        }
        .fullScreenCover(isPresented: $model.showsProfilePicker) {
            WhoIsWatchingView()
        }
        .overlay(alignment: .top) {
            if let status = model.tuningChannel.map({ "Tuning \($0)…" }) ?? model.preparingTitle.map({ "Opening \($0)…" }) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(status).font(.zed(14, .semibold)).foregroundStyle(Palette.textPrimary)
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .glassEffect(.regular, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.tuningChannel)
        .animation(.snappy, value: model.preparingTitle)
        // While the player is up it shows these itself.
        .alert("Live TV", isPresented: Binding(get: { model.liveError != nil && model.playingVideo == nil }, set: { if !$0 { model.liveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.liveError ?? "")
        }
        .alert("Couldn't Play", isPresented: Binding(get: { model.playbackError != nil && model.playingVideo == nil }, set: { if !$0 { model.playbackError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.playbackError ?? "")
        }
    }

    private var tabs: some View {
        @Bindable var model = model

        return TabView(selection: $model.selectedTab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                HomeView()
            }
            Tab("Library", systemImage: "rectangle.stack", value: AppTab.library) {
                LibraryView()
            }
            Tab("Live", systemImage: "dot.radiowaves.left.and.right", value: AppTab.live) {
                LiveView()
            }
            Tab("Audio", systemImage: "waveform", value: AppTab.audio) {
                AudioView()
            }
            if sizeClass != .compact {
                Tab("Books", systemImage: "book", value: AppTab.books) {
                    BooksView()
                }
            }
            Tab(value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // Choosing Search goes straight to typing.
        .tabViewSearchActivation(.searchTabSelection)
        // On iPhone a shrunken bar puts the mini player beside the tab button, where it catches the tap.
        .tabBarMinimizeBehavior(UIDevice.current.userInterfaceIdiom == .phone ? .never : .onScrollDown)
        .modifier(MiniPlayerAccessory(shown: model.audio.current != nil))
        .tabViewSidebarHeader {
            TransfuseWordmark()
                .padding(.vertical, 8)
        }
        .tabViewSidebarBottomBar {
            ProfileFooter()
        }
    }
}

/// The mini player, only while there's something to play.
private struct MiniPlayerAccessory: ViewModifier {
    var shown: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: shown) { MiniPlayerBar() }
        } else {
            content.tabViewBottomAccessory { MiniPlayerBar() }
        }
    }
}

private struct ProfileFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.showsSettings = true
        } label: {
            HStack(spacing: 11) {
                Avatar(name: model.profileName, photo: model.activeProfile.photo)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.profileName).font(.zed(14, .semibold)).foregroundStyle(Palette.textPrimary)
                    Text("Home").font(.zed(12)).foregroundStyle(Palette.textTertiary)
                }
                Spacer()
                Image(systemName: "gearshape").foregroundStyle(Palette.textSecondary)
            }
            .padding(8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.profileName), Settings")
    }
}

/// Avatar button in each tab's toolbar; opens Settings › Sources & Integrations.
struct ProfileButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.showsSettings = true
        } label: {
            Avatar(name: model.profileName, size: 30, photo: model.activeProfile.photo)
        }
        .accessibilityLabel("Profile and settings")
    }
}

extension View {
    /// Standard tab chrome: hidden nav title (screens draw their own headers) and the profile button.
    func tabChrome() -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) { ProfileButton() }
        }
        .background(Palette.background.ignoresSafeArea())
    }
}
