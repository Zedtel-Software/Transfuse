import GameController
import SwiftUI
import UIKit

/// Settings hub: every settings screen from the design in one place.
struct SettingsView: View {
    enum Route: Hashable {
        case sources, profiles, appearance, devices, dvr, favorites, equalizer, fallbacks
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @AppStorage("timeWarp") private var timeWarp = false
    @AppStorage("prewarm") private var prewarm = true
    @AppStorage("timeWarpMinutes") private var timeWarpMinutes = 60

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink(value: Route.profiles) {
                        HStack(spacing: 14) {
                            ProfileAvatar(profile: model.activeProfile, size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.activeProfile.name).font(.zed(17, .semibold))
                                Text("\(model.activeProfile.role) · Switch or manage profiles").font(.zCaption).foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Library & Live TV") {
                    row(.sources, "Sources & Integrations", "server.rack", 170)
                    row(.dvr, "Recording Storage", "externaldrive", 200)
                    row(.favorites, "Favorite Channels", "star", 45)
                }

                Section("Playback") {
                    Picker(selection: Binding(
                        get: { model.autoSkip.isEmpty ? 0 : (model.autoSkip.count == SkipSegment.Kind.allCases.count ? 2 : 1) },
                        set: { value in model.autoSkip = value == 0 ? [] : (value == 2 ? Set(SkipSegment.Kind.allCases) : [.intro]) }
                    )) {
                        Text("Off").tag(0)
                        Text("Intro only").tag(1)
                        Text("Intro · Ads · Outro").tag(2)
                    } label: {
                        Label("Smart Skip", systemImage: "forward.fill")
                    }
                    Toggle(isOn: $prewarm) {
                        Label("Warm up channels", systemImage: "flame")
                        Text("Starts your favourites and nearby channels early, so they tune instantly. Makes your server work harder while Live TV is open.")
                    }
                    Toggle(isOn: $timeWarp) {
                        Label("Time Warp on live TV", systemImage: "gobackward")
                        Text("Supported on every Diffuse channel. Needs to be configured for non-Diffuse channels. Where your provider keeps an archive, earlier shows can be played from a channel's page.")
                    }
                    if timeWarp {
                        Picker("Keep up to", selection: $timeWarpMinutes) {
                            ForEach([30, 60, 120, 240], id: \.self) { Text("\($0) minutes").tag($0) }
                        }
                    }
                    Toggle(isOn: Bindable(model).resumesAudioAfterVideo) {
                        Label("Resume audio after video", systemImage: "play.circle")
                        Text("Music, radio and podcasts pause when a video starts. With this on, they carry on once it's closed.")
                    }
                    Toggle(isOn: Bindable(model).alertsNewEpisodes) {
                        Label("New episode alerts", systemImage: "bell")
                    }
                    row(.equalizer, "Equalizer", "slider.vertical.3", 40)
                }

                Section("Appearance & Devices") {
                    row(.appearance, "Appearance", "paintpalette", 300)
                    row(.devices, "Devices & Battery", "battery.75percent", 145)
                }

                Section("Advanced") {
                    if model.diffuseMode == .provider {
                        row(.fallbacks, "Fallback URLs", "arrow.triangle.branch", 220)
                    }
                    Toggle(isOn: Bindable(model.jellyfin).readsMKVs) {
                        Label("Read MKVs on this device (trial)", systemImage: "flask")
                        Text("Plays MKVs from Jellyfin without the server converting them. Files that can't be played this way still go through the server. Applies to the next video you start.")
                    }
                }

                ResetSection()

                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 6) {
                            TransfuseWordmark(markSize: 28)
                            Text("Version 0.1 (\(Bundle.main.object(forInfoDictionaryKey: "BuildStamp") as? String ?? "unstamped")) · the future is somebody else's problem™").font(.zed(11)).foregroundStyle(Palette.textTertiary)
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .font(.zed(15))
            .tint(Palette.accent)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .sources: SourcesView(embedded: true)
                case .profiles: ManageProfilesView()
                case .appearance: AppearanceView()
                case .devices: DevicesView()
                case .dvr: DVRProvidersView()
                case .favorites: ManageFavoritesView()
                case .equalizer: EqualizerView()
                case .fallbacks: FallbackURLsView()
                }
            }
            .navigationDestination(for: LiveRoute.self) { route in
                if case .lineup = route { ChannelLineupView() }
            }
        }
    }

    private func row(_ route: Route, _ title: String, _ systemImage: String, _ hue: Double) -> some View {
        NavigationLink(value: route) {
            Label {
                Text(title)
            } icon: {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.tile(hue: hue, brightness: 0.6))
                    .frame(width: 29, height: 29)
                    .overlay(Image(systemName: systemImage).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white))
            }
        }
    }
}

/// Appearance (design 11a theme picker + 12a theme colour with live Retromodern preview).
struct AppearanceView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var settings: ThemeSettings { ThemeSettings.shared }

    var body: some View {
        @Bindable var settings = settings

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Pick a theme and an accent colour. The colour recolours every theme, including the Retromodern guide.")
                    .font(.zed(14)).foregroundStyle(Palette.textSecondary)

                Eyebrow(text: "Theme").padding(.top, 10)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], spacing: 18) {
                    ForEach(ThemeSettings.Theme.allCases.filter { $0 != .retromodern }) { theme in
                        Button { withAnimation(.snappy) { settings.theme = theme } } label: {
                            ThemeCard(theme: theme, active: settings.theme == theme)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Eyebrow(text: "Guide theme").padding(.top, 18)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], spacing: 18) {
                    ForEach([ThemeSettings.Theme.modern, .retromodern]) { theme in
                        let retro = theme == .retromodern
                        Button { withAnimation(.snappy) { settings.retroGuide = retro } } label: {
                            ThemeCard(theme: theme, active: settings.retroGuide == retro)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Eyebrow(text: "Accent colour").padding(.top, 18)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 16)], spacing: 16) {
                    ForEach(AccentSwatch.all) { swatch in
                        Button { withAnimation(.snappy) { settings.accent = swatch } } label: {
                            VStack(spacing: 9) {
                                Circle()
                                    .fill(swatch.isZedtel ? LinearGradient(colors: [Palette.Zedtel.tealLight, Palette.Zedtel.teal], startPoint: .topLeading, endPoint: .bottomTrailing) : swatch.swatchGradient)
                                    .frame(width: 64, height: 64)
                                    .overlay(alignment: .topTrailing) {
                                        if swatch.isZedtel { Circle().fill(Palette.Zedtel.gold).frame(width: 12, height: 12).padding(10) }
                                    }
                                    .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                                    .padding(4)
                                    .overlay(Circle().strokeBorder(settings.accent == swatch ? swatch.color : .clear, lineWidth: 3))
                                Text(swatch.name).font(.zed(12, .semibold)).foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(swatch.name)
                        .accessibilityAddTraits(settings.accent == swatch ? .isSelected : [])
                    }
                }

                Eyebrow(text: "Live preview · Retromodern guide").padding(.top, 18)
                RetroPreview(palette: RetroPalette(hue: settings.retroHue))

                Eyebrow(text: "Options").padding(.top, 18)
                GroupCard {
                    Toggle(isOn: $settings.matchSystemAppearance) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Match system appearance").font(.zed(15, .semibold))
                            Text("Follow Light / Dark automatically").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 15)
                    Divider()
                    Toggle(isOn: $settings.retroSounds) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Retro sound effects").font(.zed(15, .semibold))
                            Text("Satellite-guide navigation blips & chimes").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 15)
                }
                .tint(Palette.accent)
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Appearance")
    }
}

private struct ThemeCard: View {
    var theme: ThemeSettings.Theme
    var active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview.frame(height: 150).clipped()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.rawValue).font(.zed(16, .bold)).foregroundStyle(Palette.textPrimary)
                    Text(theme.subtitle).font(.zCaption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 26, height: 26).background(Palette.accent, in: Circle())
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 15)
        }
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(active ? Palette.accent : Palette.stroke, lineWidth: 2))
        .shadow(color: active ? Palette.accent.opacity(0.25) : .clear, radius: 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        switch theme {
        case .modern:
            ZStack(alignment: .bottomLeading) {
                RadialGradient(colors: [Color(hex: 0x12403A), Color(hex: 0x071814)], center: UnitPoint(x: 0.3, y: 0.1), startRadius: 10, endRadius: 260)
                VStack(alignment: .leading) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.14)).frame(width: 26, height: 26)
                        RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)).frame(width: 26, height: 26)
                        Circle().fill(Palette.Zedtel.tealBright).frame(width: 26, height: 26)
                    }
                    Spacer()
                    Capsule().fill(.clear).frame(height: 28).glassEffect(.regular, in: Capsule())
                }
                .padding(12)
            }
        case .retromodern:
            ZStack {
                LinearGradient(colors: [Color(hex: 0x2A2A66), Color(hex: 0x1C1C48)], startPoint: .top, endPoint: .bottom)
                Stripes(spacing: 16)
                VStack(alignment: .leading) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0xFFCC00)).frame(width: 26, height: 26)
                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x22A83A)).frame(width: 26, height: 26)
                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0xEE0000)).frame(width: 26, height: 26)
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color(hex: 0x2A4DB5), Color(hex: 0x16307E)], startPoint: .top, endPoint: .bottom)).frame(height: 28)
                }
                .padding(12)
            }
        case .midnight:
            ZStack {
                Color.black
                RadialGradient(colors: [Palette.Zedtel.teal.opacity(0.35), .clear], center: .center, startRadius: 5, endRadius: 140)
                VStack(alignment: .leading) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x111111)).frame(width: 26, height: 26)
                        RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x0A0A0A)).frame(width: 26, height: 26)
                        Circle().fill(Palette.Zedtel.tealBright).frame(width: 26, height: 26)
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x0D0D0D)).frame(height: 28)
                }
                .padding(12)
            }
        }
    }
}

/// Small Retromodern guide that recolours live with the accent swatch.
private struct RetroPreview: View {
    var palette: RetroPalette

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                RetroOval(palette: palette).frame(width: 300, height: 88).offset(x: -60, y: 6)
                RetroLogo(palette: palette, size: 15).padding(.leading, 40)
                HStack {
                    Spacer()
                    PalePill {
                        VStack(spacing: 0) {
                            Text(Date.now, format: .dateTime.weekday().day().month()).font(RetroPalette.font(12))
                            Text("6:59 pm").font(RetroPalette.font(12))
                        }
                    }
                    .padding(.trailing, 16)
                }
            }
            .frame(height: 96)
            .clipped()
            HStack(spacing: 0) {
                Text(Date.now, format: .dateTime.weekday().day().month()).foregroundStyle(RetroPalette.gold).frame(width: 120, alignment: .leading).padding(.leading, 12)
                Text("9:30 pm").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                Text("10:00 pm").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
            }
            .font(RetroPalette.font(12))
            .foregroundStyle(.white)
            .frame(height: 30)
            .background(LinearGradient(colors: [palette.headerTop, palette.headerBottom], startPoint: .top, endPoint: .bottom))
            VStack(spacing: 5) {
                previewRow("205", "CTV-M", "The Sopranos", selected: true)
                previewRow("208", "CBC-O", "NHL — COL @ VAN", selected: false)
            }
            .padding(5)
        }
        .background(LinearGradient(colors: [palette.backgroundTop, palette.backgroundBottom], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 16)
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("Retromodern guide preview")
    }

    private func previewRow(_ number: String, _ call: String, _ title: String, selected: Bool) -> some View {
        HStack(spacing: 5) {
            VStack(spacing: 0) {
                Text(number).font(RetroPalette.font(14)).foregroundStyle(Color(hex: 0x1A1830))
                Text(call).font(RetroPalette.font(8)).foregroundStyle(RetroPalette.paleSub)
            }
            .frame(width: 110, height: 40)
            .background(LinearGradient(colors: [Color(hex: 0xE6E6F0), Color(hex: 0xC4C4DA)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 9))
            Text(title)
                .font(RetroPalette.font(13))
                .foregroundStyle(selected ? Color(hex: 0x1A1830) : Color(hex: 0xEEF0FF))
                .frame(maxWidth: .infinity, maxHeight: 40)
                .background(LinearGradient(colors: selected ? [Color(hex: 0xE4E3EE), Color(hex: 0xC2C0D6)] : [palette.cellTop, palette.cellBottom], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color(hex: 0xF2F1F8) : palette.cellBorder, lineWidth: 1))
        }
    }
}

/// Devices & Battery (design 12a): remotes, controllers and headphones.
struct DevicesView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var devices: [Device] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("This device and connected game controllers.")
                    .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                    .padding(.bottom, 6)
                ForEach(devices) { device in
                    HStack(spacing: 18) {
                        Image(systemName: icon(device.kind))
                            .font(.system(size: 22))
                            .foregroundStyle(Palette.textPrimary)
                            .frame(width: 52, height: 52)
                            .background(Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name).font(.zed(16, .semibold)).foregroundStyle(Palette.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Text("\(device.kindLabel) · \(Text(status(device)).foregroundStyle(statusColor(device)))")
                                .font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                                .lineLimit(2)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        Text("\(Int(device.battery * 100))%")
                            .font(.zed(17, .bold)).monospacedDigit()
                            .foregroundStyle(batteryColor(device.battery))
                            .fixedSize()
                        if sizeClass == .regular {
                            BatteryGlyph(level: device.battery, color: batteryColor(device.battery))
                        }
                        if device.charging {
                            Image(systemName: "bolt.fill").foregroundStyle(Palette.success)
                        }
                    }
                    .padding(.horizontal, sizeClass == .regular ? 20 : 14).padding(.vertical, 18)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                    .accessibilityElement(children: .combine)
                }
                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: "info.circle").foregroundStyle(Palette.textSecondary)
                    Text("iOS doesn't let apps read the battery of headphones or remotes. Low devices are flagged in red.")
                        .font(.zed(13.5)).foregroundStyle(Palette.textSecondary)
                }
                .padding(.horizontal, 18).padding(.vertical, 15)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 6)
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle("Devices & Battery")
        .task {
            UIDevice.current.isBatteryMonitoringEnabled = true
            while !Task.isCancelled {
                devices = Self.connected()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// What iOS can report: this device and game controllers that have a battery.
    private static func connected() -> [Device] {
        var found: [Device] = []
        let own = UIDevice.current
        if own.batteryLevel >= 0 {
            found.append(Device(name: own.name, kindLabel: own.model, kind: .device, battery: Double(own.batteryLevel),
                                charging: own.batteryState == .charging || own.batteryState == .full))
        }
        for controller in GCController.controllers() {
            guard let battery = controller.battery else { continue }
            found.append(Device(name: controller.vendorName ?? "Controller", kindLabel: "Game Controller", kind: .controller,
                                battery: Double(battery.batteryLevel), charging: battery.batteryState == .charging))
        }
        return found
    }

    private func icon(_ kind: Device.Kind) -> String {
        switch kind {
        case .device: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        case .remote: "appletvremote.gen4"
        case .controller: "gamecontroller"
        case .earbuds: "airpodspro"
        case .headphones: "headphones"
        }
    }

    private func status(_ device: Device) -> String {
        device.charging ? "Charging" : (device.battery <= 0.2 ? "Low battery" : "Connected")
    }

    private func statusColor(_ device: Device) -> Color {
        device.charging ? Palette.success : (device.battery <= 0.2 ? Palette.live : Palette.textSecondary)
    }

    private func batteryColor(_ level: Double) -> Color {
        level > 0.5 ? Palette.success : (level > 0.2 ? Palette.highlight : Palette.live)
    }
}

private struct BatteryGlyph: View {
    var level: Double
    var color: Color

    var body: some View {
        HStack(spacing: 1) {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Palette.textTertiary, lineWidth: 2)
                .frame(width: 52, height: 24)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 44 * level, height: 16).padding(.leading, 4)
                }
            RoundedRectangle(cornerRadius: 1).fill(Palette.textTertiary).frame(width: 3, height: 8)
        }
        .accessibilityHidden(true)
    }
}
