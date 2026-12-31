import SwiftUI

/// Settings › Advanced › Fallback URLs: your own addresses, used only while Diffuse is down.
struct FallbackURLsView: View {
    enum Service: String, CaseIterable, Identifiable {
        case jellyfin = "Jellyfin", calibre = "Calibre", pinepods = "PinePods"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @State private var editing: Service?
    @State private var showsIPTV = false

    var body: some View {
        List {
            Section {
                ForEach(Service.allCases) { service in
                    row(service.rawValue, address(service)) { editing = service }
                }
                row("Live TV (M3U + XMLTV)", model.iptv.isConfigured ? model.iptv.summary : nil) { showsIPTV = true }
            } footer: {
                Text("Everything comes from Diffuse. These are used only while it's down.")
            }
        }
        .navigationTitle("Fallback URLs")
        .sheet(item: $editing) { FallbackEditView(service: $0) }
        .sheet(isPresented: $showsIPTV) { IPTVSettingsView() }
    }

    private func address(_ service: Service) -> String? {
        switch service {
        case .jellyfin: model.fallbacks.jellyfin?.url
        case .calibre: model.fallbacks.calibre?.url
        case .pinepods: model.fallbacks.pinepods?.url
        }
    }

    private func row(_ title: String, _ detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Palette.textPrimary)
                Text(detail ?? "Not set").font(.zCaption).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// One fallback address. It's tried before it's saved.
private struct FallbackEditView: View {
    let service: FallbackURLsView.Service

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var user = ""
    @State private var secret = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $address).keyboardType(.URL)
                    if service != .pinepods { TextField("Username", text: $user) }
                    SecureField(service == .pinepods ? "API key" : "Password", text: $secret)
                } footer: {
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                if isSet {
                    Section {
                        Button("Remove", role: .destructive) {
                            Task {
                                await model.saveFallbacks { set(&$0, nil) }
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle(service.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseToolbar { dismiss() }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Checking…" : "Save", action: save)
                        .disabled(address.isEmpty || saving || (service == .jellyfin && user.isEmpty) || (service == .pinepods && secret.isEmpty))
                }
            }
            .onAppear {
                switch service {
                case .jellyfin: (address, user) = (model.fallbacks.jellyfin?.url ?? "", model.fallbacks.jellyfin?.user ?? "")
                case .calibre: (address, user) = (model.fallbacks.calibre?.url ?? "", model.fallbacks.calibre?.user ?? "")
                case .pinepods: address = model.fallbacks.pinepods?.url ?? ""
                }
            }
        }
    }

    private var isSet: Bool {
        switch service {
        case .jellyfin: model.fallbacks.jellyfin != nil
        case .calibre: model.fallbacks.calibre != nil
        case .pinepods: model.fallbacks.pinepods != nil
        }
    }

    private func set(_ sources: inout SharedSources, _ found: SharedSources?) {
        switch service {
        case .jellyfin: sources.jellyfin = found?.jellyfin
        case .calibre: sources.calibre = found?.calibre
        case .pinepods: sources.pinepods = found?.pinepods
        }
    }

    private func save() {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                let found = try await check()
                await model.saveFallbacks { set(&$0, found) }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func check() async throws -> SharedSources {
        let invalid = ServerError(status: 0, message: "That doesn't look like a server address.")
        var found = SharedSources()
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        switch service {
        case .jellyfin:
            found.jellyfin = try await model.jellyfin.signIn(to: text, username: user, password: secret)
        case .calibre:
            guard let url = CalibreConnection.catalogURL(text) else { throw invalid }
            _ = try await OPDSClient(username: user, password: secret, library: url).feed(url)
            found.calibre = .init(url: url.absoluteString, user: user, password: secret)
        case .pinepods:
            if !text.contains("://") { text = "https://" + text }
            guard let url = URL(string: text) else { throw invalid }
            let key = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try await PinePodsAPI(base: url, key: key).userID()
            found.pinepods = .init(url: text, key: key)
        }
        return found
    }
}
