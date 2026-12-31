import PhotosUI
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
            .overlay {
                if let image = profile.photo.flatMap(UIImage.init(data:)) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
                }
            }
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
    @State private var pinRequest: PINRequest?
    /// An adult's PIN was entered to open Manage Profiles.
    @State private var verified = false

    /// Manage Profiles, which from a kids profile takes an adult's PIN.
    private func manage() {
        verified = false
        guard model.isKidsMode, let lock = model.adultLock(then: { verified = true; managing = true }) else {
            managing = true
            return
        }
        pinRequest = lock
    }

    private func choose(_ profile: Profile) {
        if let lock = model.lock(on: profile, then: { model.use(profile) }) { pinRequest = lock }
        else { model.use(profile) }
    }

    var body: some View {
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
                    Button { choose(profile) } label: {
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
                    Button { manage() } label: {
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
            Button { manage() } label: {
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
        .sheet(isPresented: $managing) { NavigationStack { ManageProfilesView(adultVerified: verified) } }
        .pinGate($pinRequest)
    }
}

/// Settings › Profiles (design 13a iPad) and Switch Profile (iPhone).
struct ManageProfilesView: View {
    /// An adult's PIN was just entered to get here.
    var adultVerified = false

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Profile?
    @State private var pinRequest: PINRequest?
    @State private var unlocked = false

    private func choose(_ profile: Profile) {
        if let lock = model.lock(on: profile, adultVerified: adultVerified || unlocked, then: { model.use(profile) }) { pinRequest = lock }
        else { model.use(profile) }
    }

    @ViewBuilder var body: some View {
        // From Settings on a kids profile, the list is behind an adult's PIN too.
        if model.isKidsMode && !adultVerified && !unlocked && !model.adults.isEmpty {
            ContentUnavailableView {
                Label("Profiles are locked", systemImage: "lock")
            } actions: {
                Button("Enter an adult's PIN") { pinRequest = model.adultLock { unlocked = true } }
            }
            .background(Palette.background.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .pinGate($pinRequest)
        } else {
            list
        }
    }

    private var list: some View {
        @Bindable var model = model

        return ScrollView {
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
                        Button { choose(profile) } label: {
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
                        var number = 1
                        while model.profiles.contains(where: { model.isTaken(number == 1 ? "Guest" : "Guest \(number)", by: $0) }) { number += 1 }
                        let guest = Profile(name: number == 1 ? "Guest" : "Guest \(number)", role: "Standard", hue: 300, isKid: false, hasPIN: false)
                        model.profiles.append(guest)
                        editing = guest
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
                    if model.activeProfile.hasPIN {
                        Divider()
                        Button("Change PIN") { pinRequest = PINRequest(kind: .change, profiles: [model.activeProfile]) }
                            .font(.zed(15, .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18).padding(.vertical, 15)
                    }
                    Divider()
                    Toggle(isOn: $model.kidsLimits) {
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
        .pinGate($pinRequest)
        .sheet(item: $editing) { ProfileEditor(original: $0) }
    }

    private var pinBinding: Binding<Bool> {
        Binding(
            get: { model.activeProfile.hasPIN },
            set: { on in
                // The switch moves once the PIN has been chosen or entered.
                pinRequest = PINRequest(kind: on ? .create : .remove, profiles: [model.activeProfile])
            }
        )
    }
}

/// Name, picture and kind of one profile.
private struct ProfileEditor: View {
    let original: Profile

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Profile
    @State private var picked: PhotosPickerItem?
    @State private var problem: String?
    @State private var pinRequest: PINRequest?

    init(original: Profile) {
        self.original = original
        _draft = State(initialValue: original)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        ProfileAvatar(profile: draft, size: 110)
                        PhotosPicker("Choose Photo", selection: $picked, matching: .images)
                        if draft.photo != nil {
                            Button("Remove Photo", role: .destructive) { draft.photo = nil; picked = nil }
                        }
                    }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity)
                }
                Section {
                    TextField("Name", text: $draft.name)
                } header: {
                    Text("Name")
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Palette.live) }
                }
                Section {
                    Toggle("Kids Profile", isOn: $draft.isKid)
                        .disabled(model.isLastAdult(original))
                } footer: {
                    if model.isLastAdult(original) { Text("One profile has to stay an adult.") }
                }
                if model.profiles.count > 1 && !model.isLastAdult(original) {
                    Section {
                        Button("Delete Profile", role: .destructive) { model.delete(original); dismiss() }
                    }
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task(id: picked) {
                guard let data = try? await picked?.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
                draft.photo = Self.thumbnail(image)
            }
            .pinGate($pinRequest)
        }
    }

    private func save() {
        let others = model.adults.filter { $0.id != original.id }
        // A new kids profile needs an adult who can get out of it.
        if draft.isKid && !original.isKid, let adult = others.first, !others.contains(where: \.hasPIN) {
            pinRequest = PINRequest(kind: .create, profiles: [adult],
                                    reason: "Kids mode needs an adult's PIN, so it can't be left without one.", done: { store() })
            return
        }
        store()
    }

    private func store() {
        // The PIN switch may have moved while this was open.
        draft.hasPIN = model.profiles.first { $0.id == original.id }?.hasPIN ?? draft.hasPIN
        if model.save(draft, replacing: original) {
            if draft.isKid && model.isKidsMode { model.showsSettings = false }
            dismiss()
        } else {
            problem = "Another profile already has that name."
        }
    }

    /// A 320-pixel square from the middle: enough for any avatar and small enough to keep in settings.
    private static func thumbnail(_ image: UIImage) -> Data? {
        let side: CGFloat = 320
        let scale = side / max(1, min(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }
}

/// Kids library (design 14a). With the content limits on, only what Jellyfin rates for
/// children; off, the whole library and live TV. Settings stay out of reach either way.
struct KidsHomeView: View {
    @Environment(AppModel.self) private var model

    private static let ratings = ["G", "TV-Y", "TV-Y7", "TV-G"]

    @State private var titles: [JellyfinItem] = []
    @State private var loading = true
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                if !model.kidsLimits && model.hasLiveTV {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(model.liveChannels, id: \.key) { channel in
                                Button(channel.name) { model.watchLive(channel) }.buttonStyle(.glass)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.top, 12)
                }
                if titles.isEmpty {
                    if loading {
                        ProgressView().padding(.top, 120)
                    } else {
                        ContentUnavailableView("Nothing for kids yet", systemImage: "face.smiling",
                                               description: Text(failure ?? "Films and shows rated G, TV-Y, TV-Y7 or TV-G in Jellyfin show up here."))
                            .padding(.top, 120)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 16)], alignment: .leading, spacing: 18) {
                        ForEach(titles) { item in
                            if item.type == "Series" {
                                NavigationLink(value: item) { PosterCard(movie: model.jellyfin.movie(item)) }.buttonStyle(.plain)
                            } else {
                                Button { model.playJellyfin(item) } label: { PosterCard(movie: model.jellyfin.movie(item)) }.buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("\(model.profileName)'s Zone")
            .navigationDestination(for: JellyfinItem.self) { JellyfinItemDestination(item: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.showsProfilePicker = true } label: { Image(systemName: "person.crop.circle") }
                        .accessibilityLabel("Switch profile")
                }
            }
            .task(id: [model.kidsLimits, model.jellyfin.isConnected]) { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        failure = nil
        do {
            titles = try await model.jellyfin.titles(rated: model.kidsLimits ? Self.ratings : [])
        } catch {
            titles = []
            failure = "Couldn't load the library. \(error.localizedDescription)"
        }
    }
}
