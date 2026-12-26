import SwiftUI

/// Settings › Sources › API Keys: the key slots for Trakt, TheTVDB and OpenSubtitles. Keys
/// built into the app (Config/Secrets.xcconfig) show as "Built in"; anything typed here is
/// kept in the Keychain and used instead.
struct APIKeysView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Only show one service's slots (opened from its row).
    var service: String? = nil

    @State private var drafts: [APIKeySlot: String] = [:]

    private var slots: [APIKeySlot] { APIKeySlot.allCases.filter { service == nil || $0.service == service } }
    private var services: [String] { slots.map(\.service).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    var body: some View {
        Form {
            ForEach(services, id: \.self) { name in
                Section {
                    ForEach(slots.filter { $0.service == name }) { slot in slotRow(slot) }
                } header: {
                    Text(name)
                } footer: {
                    Text(slots.first { $0.service == name }?.help ?? "")
                }
            }
            Section {
                Text("Keys typed here stay in this device's Keychain. Leave a field empty to use the key the app was built with.")
                    .font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
        }
        .navigationTitle(service.map { "\($0) Key" } ?? "API Keys")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
        .onAppear {
            for slot in slots where APIKeys.isEntered(slot) { drafts[slot] = APIKeys.value(slot) }
        }
    }

    private func slotRow(_ slot: APIKeySlot) -> some View {
        let binding = Binding { drafts[slot] ?? "" } set: { drafts[slot] = $0 }
        let builtIn = APIKeys.builtIn(slot) != nil
        let prompt = Text(builtIn ? "Built in" : (slot.isOptional ? "Optional" : "Not set"))
        return LabeledContent(slot.label) {
            Group {
                if slot.isSecret {
                    SecureField(slot.label, text: binding, prompt: prompt)
                } else {
                    TextField(slot.label, text: binding, prompt: prompt)
                }
            }
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.mono(13))
        }
    }

    private func save() {
        for slot in slots { APIKeys.set(drafts[slot], for: slot) }
        model.trakt.updateState()
        dismiss()
    }
}

/// Settings › Sources › Trakt: sign in with a code (entered at trakt.tv/activate on any
/// device), then what's played in Transfuse is scrobbled.
struct TraktConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var editingKeys = false

    private var trakt: TraktConnection { model.trakt }

    var body: some View {
        NavigationStack {
            Form {
                switch trakt.state {
                case .needsKeys:
                    Section {
                        Text("Trakt needs the app's client ID and secret. Create an API app on trakt.tv, then add its keys.")
                        Button("Add Trakt Keys") { editingKeys = true }
                    }
                case .signedOut, .failed:
                    if case .failed(let reason) = trakt.state {
                        Section { Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.live) }
                    }
                    Section {
                        Button("Sign In to Trakt") { Task { await trakt.beginSignIn() } }
                    } footer: {
                        Text("You'll get a code to enter at trakt.tv/activate, on this device or any other.")
                    }
                case .signingIn(let code):
                    Section {
                        VStack(spacing: 14) {
                            Text(code.userCode)
                                .font(.mono(34, .bold)).tracking(4)
                                .foregroundStyle(Palette.textPrimary)
                                .textSelection(.enabled)
                            Button("Open \(URL(string: code.verificationUrl)?.host() ?? "trakt.tv")") {
                                UIPasteboard.general.string = code.userCode
                                if let url = URL(string: code.verificationUrl) { openURL(url) }
                            }
                            .buttonStyle(.glass)
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Waiting for you to approve…").font(.zCaption).foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    } footer: {
                        Text("Enter the code at \(code.verificationUrl). It's copied when you open the page.")
                    }
                    Section { Button("Cancel", role: .cancel) { trakt.cancelSignIn() } }
                case .signedIn:
                    Section {
                        LabeledContent("Account", value: trakt.username ?? "Signed in")
                        if let last = trakt.lastScrobble { LabeledContent("Last", value: last) }
                    } footer: {
                        Text("Movies and episodes from Jellyfin, and recordings matched on TheTVDB, are scrobbled as you watch. Trakt marks them watched past 80%.")
                    }
                    if !trakt.recent.isEmpty {
                        Section("Recently Watched") {
                            ForEach(trakt.recent) { entry in
                                LabeledContent(entry.title, value: entry.watchedAt.formatted(.relative(presentation: .named)))
                            }
                        }
                    }
                    Section { Button("Sign Out", role: .destructive) { Task { await trakt.signOut() } } }
                }
                if trakt.state != .needsKeys {
                    Section { Button("API Keys…") { editingKeys = true } }
                }
            }
            .navigationTitle("Trakt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $editingKeys) { NavigationStack { APIKeysView(service: "Trakt") } }
            .task { if trakt.isSignedIn { await trakt.loadProfile() } }
        }
    }
}

/// Settings › Sources › TheTVDB: artwork and episode names for DVR recordings.
struct TVDBSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editingKeys = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("API Key", value: APIKeys.hasTVDB ? (APIKeys.isEntered(.tvdbAPIKey) ? "Entered" : "Built in") : "Not set")
                    LabeledContent("Matched", value: "\(model.tvdb.matches.count) recordings")
                    Button(APIKeys.hasTVDB ? "Change Key…" : "Add Key…") { editingKeys = true }
                } footer: {
                    Text("Recordings are matched by title and the day they aired, for series artwork, the episode's name and number, and Trakt scrobbling.")
                }
                Section {
                    Button("Match Again", role: .destructive) { model.tvdb.forget() }
                } footer: {
                    Text("Forgets the matches so recordings are looked up again.")
                }
            }
            .navigationTitle("TheTVDB")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $editingKeys) { NavigationStack { APIKeysView(service: "TheTVDB") } }
        }
    }
}

/// Settings › Sources › OpenSubtitles: languages to look for and an optional account (more
/// downloads a day).
struct OpenSubtitlesSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var failure: String?
    @State private var editingKeys = false

    private var subtitles: OpenSubtitlesConnection { model.openSubtitles }
    private static let common = ["en", "fr", "es", "de", "it", "pt-br", "pt-pt", "nl", "sv", "pl", "ru", "ja", "ko", "zh-cn", "ar", "hi"]

    var body: some View {
        NavigationStack {
            Form {
                if !subtitles.isAvailable {
                    Section {
                        Text("OpenSubtitles needs an API key from opensubtitles.com › API Consumers.")
                        Button("Add Key…") { editingKeys = true }
                    }
                }
                Section {
                    ForEach(Self.common, id: \.self) { code in
                        let on = subtitles.languages.contains(code)
                        Button {
                            if on { subtitles.languages.removeAll { $0 == code } } else { subtitles.languages.append(code) }
                        } label: {
                            HStack {
                                Text(Locale.current.localizedString(forIdentifier: code) ?? code).foregroundStyle(Palette.textPrimary)
                                Spacer()
                                if on { Image(systemName: "checkmark").foregroundStyle(Palette.accent) }
                            }
                        }
                    }
                } header: {
                    Text("Languages")
                } footer: {
                    Text("Searched in the player's Subtitles sheet.")
                }
                Section {
                    if let user = subtitles.username {
                        LabeledContent("Account", value: user)
                        if let left = subtitles.remaining { LabeledContent("Downloads Left Today", value: "\(left)") }
                        Button("Sign Out", role: .destructive) { Task { await subtitles.signOut() } }
                    } else {
                        TextField("Username", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password", text: $password).textContentType(.password)
                        Button(working ? "Signing In…" : "Sign In") { signIn() }.disabled(working || username.isEmpty || password.isEmpty || !subtitles.isAvailable)
                        if let failure { Text(failure).foregroundStyle(Palette.live) }
                    }
                } header: {
                    Text("Account")
                } footer: {
                    Text("Without an account OpenSubtitles allows 5 downloads a day; a free account allows more, VIP up to 1000.")
                }
                if subtitles.isAvailable { Section { Button("API Key…") { editingKeys = true } } }
            }
            .navigationTitle("OpenSubtitles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $editingKeys) { NavigationStack { APIKeysView(service: "OpenSubtitles") } }
        }
    }

    private func signIn() {
        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                try await subtitles.signIn(username: username, password: password)
                password = ""
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
