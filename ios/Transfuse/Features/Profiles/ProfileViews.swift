import SwiftUI

/// Rounded-square profile avatar with initial (design 13a/14a).
struct ProfileAvatar: View {
    var profile: Profile
    var size: CGFloat = 118
    var selected = false

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(RadialGradient(colors: [Color.tile(hue: profile.hue, brightness: 0.78), Color.tile(hue: profile.hue, brightness: 0.48)], center: UnitPoint(x: 0.35, y: 0.25), startRadius: 2, endRadius: size * 1.1))
            .frame(width: size, height: size)
            .overlay(Text(String(profile.name.prefix(1))).font(.zed(size * 0.41, .bold)).foregroundStyle(.white.opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
                if profile.isKid {
                    Text("KIDS").font(.zed(size * 0.085, .bold)).tracking(0.5).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.25), lineWidth: 1))
                        .padding(size * 0.07)
                }
            }
            .padding(selected ? 4 : 0)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: size * 0.2 + 4, style: .continuous).strokeBorder(.white, lineWidth: 3)
                }
            }
            .shadow(color: selected ? Color.tile(hue: profile.hue, brightness: 0.7).opacity(0.5) : .clear, radius: 10)
            .accessibilityHidden(true)
    }
}

/// Who's watching? (design 13a tvOS / 14a iPhone). Shown at launch.
struct WhoIsWatchingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var managing = false

    var body: some View {
        @Bindable var model = model
        let size: CGFloat = sizeClass == .regular ? 150 : 118

        VStack(spacing: 0) {
            TransfuseWordmark(markSize: 26)
                .padding(.top, 40)
            Text("Who's watching?")
                .font(.zed(sizeClass == .regular ? 40 : 28, .bold)).tracking(-0.6)
                .foregroundStyle(Palette.textPrimary)
                .padding(.top, 22)
            Spacer()
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(size), spacing: sizeClass == .regular ? 44 : 30), count: sizeClass == .regular ? 5 : 2),
                      spacing: 26) {
                ForEach(model.profiles) { profile in
                    Button { model.choose(profile) } label: {
                        VStack(spacing: 12) {
                            ProfileAvatar(profile: profile, size: size, selected: profile.name == model.profileName)
                            VStack(spacing: 2) {
                                Text(profile.name).font(.zed(sizeClass == .regular ? 20 : 16, .semibold)).foregroundStyle(Palette.textPrimary)
                                if sizeClass == .regular { Text(profile.role).font(.zed(13)).foregroundStyle(Palette.textTertiary) }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(profile.name), \(profile.role)\(profile.hasPIN ? ", PIN protected" : "")")
                }
                if model.profiles.count < 5 {
                    Button { managing = true } label: {
                        VStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                                .strokeBorder(Palette.textTertiary, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                                .frame(width: size, height: size)
                                .overlay(Image(systemName: "plus").font(.system(size: size * 0.3, weight: .light)).foregroundStyle(Palette.textTertiary))
                            Text("Add Profile").font(.zed(sizeClass == .regular ? 20 : 16, .semibold)).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            Button { managing = true } label: {
                Label("Manage Profiles", systemImage: "person.2.badge.gearshape")
                    .font(.zed(14, .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }
            .buttonStyle(.glass)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity)
        .background {
            RadialGradient(colors: [Palette.heroTop, Palette.background], center: UnitPoint(x: 0.5, y: 0.12), startRadius: 20, endRadius: 600).ignoresSafeArea()
        }
        .sheet(isPresented: $managing) { NavigationStack { ManageProfilesView() } }
        .fullScreenCover(item: $model.pendingPINProfile) { profile in
            PINEntryView(profile: profile)
        }
    }
}

/// PIN lock (design 14a): four dots and a keypad.
struct PINEntryView: View {
    var profile: Profile

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""

    private var complete: Bool { pin.count == 4 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.font(.zed(15, .semibold)).padding(20)
            }
            ProfileAvatar(profile: profile, size: 88).padding(.top, 20)
            Text(profile.name).font(.zed(22, .bold)).foregroundStyle(Palette.textPrimary).padding(.top, 18)
            Text(complete ? "✓ Unlocked" : (pin.isEmpty ? "Enter your 4-digit PIN" : " "))
                .font(.zed(14))
                .foregroundStyle(complete ? Palette.success : Palette.textSecondary)
                .frame(height: 20)
                .padding(.top, 6)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(i < pin.count ? Palette.textPrimary : .clear)
                        .overlay(Circle().strokeBorder(i < pin.count ? Palette.textPrimary : Palette.textTertiary, lineWidth: 2))
                        .frame(width: 16, height: 16)
                }
            }
            .padding(.top, 22)
            .accessibilityElement()
            .accessibilityLabel("\(pin.count) of 4 digits entered")

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(76), spacing: 26), count: 3), spacing: 20) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "clear", "0", "delete"], id: \.self) { key in
                    keyButton(key)
                }
            }
            .padding(.top, 40)
            Spacer()
            Label("Forgot PIN?", systemImage: "lock").font(.zed(14)).foregroundStyle(Palette.textTertiary).padding(.bottom, 34)
        }
        .frame(maxWidth: .infinity)
        .background {
            RadialGradient(colors: [Palette.heroTop, Palette.background], center: UnitPoint(x: 0.5, y: 0.12), startRadius: 20, endRadius: 600).ignoresSafeArea()
        }
        .onChange(of: pin) { _, value in
            guard value.count == 4 else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                model.unlock(profile)
            }
        }
    }

    @ViewBuilder private func keyButton(_ key: String) -> some View {
        Button {
            switch key {
            case "clear": pin = ""
            case "delete": if !pin.isEmpty { pin.removeLast() }
            default: if pin.count < 4 { pin.append(key) }
            }
        } label: {
            Group {
                switch key {
                case "clear": Text("Clear").font(.zed(14, .semibold))
                case "delete": Image(systemName: "delete.left").font(.system(size: 22))
                default: Text(key).font(.zed(30, .medium))
                }
            }
            .foregroundStyle(Int(key) == nil ? Palette.textSecondary : Palette.textPrimary)
            .frame(width: 76, height: 76)
            .background(Int(key) == nil ? Color.clear : Palette.surfaceStrong, in: Circle())
            .overlay(Circle().strokeBorder(Int(key) == nil ? .clear : Palette.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key == "delete" ? "Delete" : key)
    }
}

/// Settings › Profiles (design 13a iPad) and Switch Profile (iPhone).
struct ManageProfilesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kidsLimits = true
    @State private var editing: Profile?

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 12) {
                    Text("Signed in as").font(.zed(13)).foregroundStyle(Palette.textSecondary)
                    ProfileAvatar(profile: model.activeProfile, size: 96)
                    VStack(spacing: 2) {
                        Text(model.activeProfile.name).font(.zed(22, .bold)).foregroundStyle(Palette.textPrimary)
                        Text(model.activeProfile.role).font(.zed(13)).foregroundStyle(Palette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)

                Text("Up to 5 profiles. Each keeps its own Continue Watching, My List, and recommendations.")
                    .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                Eyebrow(text: "Switch to", size: 10.5).padding(.top, 8)
                ForEach(model.profiles) { profile in
                    HStack(spacing: 16) {
                        Button { model.choose(profile) } label: {
                            HStack(spacing: 16) {
                                ProfileAvatar(profile: profile, size: 52)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 9) {
                                        Text(profile.name).font(.zed(17, .semibold)).foregroundStyle(Palette.textPrimary)
                                        if profile.isKid { OutlineTag(text: "KIDS", tint: Palette.highlight) }
                                    }
                                    Text("\(profile.role) · PIN \(profile.hasPIN ? "on" : "off") · Autoplay on").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                                }
                                Spacer(minLength: 8)
                                if profile.name == model.profileName {
                                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 24, height: 24).background(Palette.accent, in: Circle())
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button("Edit") { editing = profile }
                            .buttonStyle(.glass)
                            .font(.zed(14, .semibold))
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                    .background(profile.name == model.profileName ? Palette.surfaceStrong : Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
                }
                if model.profiles.count < 5 {
                    Button {
                        model.profiles.append(Profile(name: "Guest", role: "Standard", hue: 300, isKid: false, hasPIN: false))
                    } label: {
                        HStack(spacing: 18) {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(Palette.textTertiary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: 52, height: 52)
                                .overlay(Image(systemName: "plus").foregroundStyle(Palette.textTertiary))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Add Profile").font(.zed(17, .semibold)).foregroundStyle(Palette.textSecondary)
                                Text("\(5 - model.profiles.count) of 5 slots remaining").font(.zed(12.5)).foregroundStyle(Palette.textTertiary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 20).padding(.vertical, 14)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                    .buttonStyle(.plain)
                }

                Eyebrow(text: "Profile Options").padding(.top, 14)
                GroupCard {
                    Toggle(isOn: pinBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Require PIN on this profile").font(.zed(15, .semibold))
                            Text("Ask for a 4-digit PIN when switching to \(model.profileName)").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 15)
                    Divider()
                    Toggle(isOn: $kidsLimits) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Kids mode content limits").font(.zed(15, .semibold))
                            Text("Hide live news & TV-MA titles for kids profiles").font(.zed(12.5)).foregroundStyle(Palette.textSecondary)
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
        .navigationTitle("Profiles")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .fullScreenCover(item: $model.pendingPINProfile) { profile in
            PINEntryView(profile: profile)
        }
        .alert("Edit Profile", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            Button("Make Kids Profile") { update { $0.isKid.toggle() } }
            Button("Delete Profile", role: .destructive) {
                if let editing { model.profiles.removeAll { $0.id == editing.id } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(editing?.name ?? "")
        }
    }

    private var pinBinding: Binding<Bool> {
        Binding(
            get: { model.activeProfile.hasPIN },
            set: { on in
                if let index = model.profiles.firstIndex(where: { $0.name == model.profileName }) { model.profiles[index].hasPIN = on }
            }
        )
    }

    private func update(_ change: (inout Profile) -> Void) {
        guard let editing, let index = model.profiles.firstIndex(where: { $0.id == editing.id }) else { return }
        change(&model.profiles[index])
    }
}

/// Kids library — "Riley's Zone" (design 14a): a brighter, walled-off home for kids profiles.
struct KidsHomeView: View {
    enum KidsSection: String, CaseIterable, Identifiable {
        case watch = "Watch", play = "Play", learn = "Learn"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @State private var section: KidsSection = .watch

    private let kidAccent = Color.tile(hue: 30, brightness: 0.85)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(colors: [Color.tile(hue: 30, brightness: 0.62), Color.tile(hue: 330, brightness: 0.48), Color.tile(hue: 265, brightness: 0.42)], startPoint: .topLeading, endPoint: .trailing)
                            .overlay { Stripes(spacing: 20) }
                            .frame(minHeight: 420)
                        LinearGradient(colors: [Color(hex: 0x171232), .clear], startPoint: .bottom, endPoint: .center).frame(minHeight: 420)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("⭐ Featured for \(model.profileName)")
                                .font(.zed(13, .bold))
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .background(.black.opacity(0.3), in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                                .padding(.bottom, 14)
                            Text("Comet & the\nCloud Kingdom").font(.zed(40, .heavy)).tracking(-1.2)
                            Text("Join Comet on a bouncy adventure above the clouds. Ages 4+ · 8 episodes.")
                                .font(.zed(16)).foregroundStyle(.white.opacity(0.7)).padding(.top, 14)
                                .frame(maxWidth: 480, alignment: .leading)
                            HStack(spacing: 12) {
                                Button { model.play(PlayableVideo(title: "Comet & the Cloud Kingdom", subtitle: "S1 · E3 · Kids", duration: 1320, position: 790)) } label: {
                                    Label("Play", systemImage: "play.fill")
                                        .font(.zed(16, .bold)).foregroundStyle(Color(hex: 0x1A1230))
                                        .padding(.horizontal, 30).padding(.vertical, 13)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                Button {} label: {
                                    Label("My Shows", systemImage: "plus").font(.zed(16, .bold)).padding(.horizontal, 6).padding(.vertical, 5)
                                }
                                .buttonStyle(.glass)
                            }
                            .padding(.top, 22)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.top, 120)
                        .padding(.bottom, 10)
                    }

                    Text("Keep Watching 🍿").font(.zed(18, .heavy)).foregroundStyle(.white).padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 13)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(MockData.kidsShows) { show in
                                Button { model.play(PlayableVideo(title: show.title, subtitle: show.subtitle, duration: 1320, position: 1320 * show.progress)) } label: {
                                    VStack(alignment: .leading, spacing: 0) {
                                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                                            .fill(LinearGradient(colors: [Color.tile(hue: show.hue, brightness: 0.75), Color.tile(hue: show.hue - 20, brightness: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 180, height: 180)
                                            .overlay(alignment: .topLeading) { Text(show.emoji).font(.system(size: 40)).padding(12) }
                                            .overlay(alignment: .bottom) { ThumbnailProgress(value: show.progress, tint: .white).frame(height: 5) }
                                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 2))
                                        Text(show.title).font(.zed(15, .bold)).lineLimit(1).foregroundStyle(.white).padding(.top, 10)
                                        Text(show.subtitle).font(.zed(12.5)).foregroundStyle(.white.opacity(0.45)).padding(.top, 2)
                                    }
                                    .frame(width: 180, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 22)
                    }
                    Text("Safe content only · grown-up profiles need a PIN")
                        .font(.zed(12)).foregroundStyle(.white.opacity(0.4))
                        .frame(maxWidth: .infinity).padding(.vertical, 28)
                }
            }
            .ignoresSafeArea(edges: .top)
            .background(RadialGradient(colors: [Color(hex: 0x2A2350), Color(hex: 0x171232), Color(hex: 0x0E0B22)], center: UnitPoint(x: 0.22, y: -0.08), startRadius: 50, endRadius: 900).ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 10) {
                        ProfileAvatar(profile: model.activeProfile, size: 34)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(model.profileName)'s Zone").font(.zed(15, .heavy))
                            Text("Kids profile").font(.zed(10)).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                }
                ToolbarItem(placement: .principal) {
                    Picker("Section", selection: $section) {
                        ForEach(KidsSection.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.showsProfilePicker = true } label: { Image(systemName: "person.crop.circle") }
                        .accessibilityLabel("Switch profile")
                }
            }
            .environment(\.colorScheme, .dark)
            .tint(kidAccent)
        }
    }
}
