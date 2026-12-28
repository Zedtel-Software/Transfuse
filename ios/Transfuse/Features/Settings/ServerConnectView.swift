import SwiftUI

/// Settings › Sources › Diffuse: connect to the DVR server on your network.
struct ServerConnectView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var reveal = false
    @State private var working = false
    @State private var error: String?
    @State private var discovery = ServerDiscovery()
    @State private var resolving: String?
    @State private var remoteAddress = ""
    @State private var remoteError: String?
    @State private var checkingRemote = false
    @FocusState private var passwordFocused: Bool

    private var server: ServerConnection { model.server }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SheetHeader(systemImage: "server.rack", title: "Diffuse",
                                subtitle: server.isConnected ? "Connected · \(server.name)" : "Record live TV on your own DVR",
                                tint: Color.tile(hue: 165, brightness: 0.7))
                        .padding(.bottom, 10)
                    if server.isConnected { connected } else { form }
                }
                .padding(22)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Diffuse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseToolbar { dismiss() } }
        }
        .onAppear { if address.isEmpty { address = server.baseURL?.absoluteString ?? "" } }
        .task(id: server.isConnected) {
            if server.isConnected { discovery.stop() } else { discovery.start() }
        }
        .onDisappear { discovery.stop() }
    }

    // MARK: Away from home

    @ViewBuilder private var awayFromHome: some View {
        Eyebrow(text: "Away From Home", size: 10.5).padding(.top, 10)
        field {
            TextField(server.status?.publicUrl ?? "https://dvr.example.com or nas.tailnet.ts.net", text: $remoteAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .submitLabel(.done)
                .onSubmit(saveRemote)
        }
        .onAppear { remoteAddress = server.customRemoteURL?.absoluteString ?? "" }
        HStack(spacing: 10) {
            if checkingRemote { ProgressView() }
            Text(remoteSummary).font(.zed(12.5)).foregroundStyle(remoteError == nil ? Palette.textSecondary : Palette.live)
        }
        if remoteAddress != (server.customRemoteURL?.absoluteString ?? "") {
            WideButton(title: "Save Away Address", systemImage: "checkmark", prominent: false, action: saveRemote)
        }
    }

    private var remoteSummary: String {
        if let remoteError { return remoteError }
        if let remote = server.remoteURL {
            let source = server.customRemoteURL == nil ? "set on the server" : "set here"
            return "Away from your network, Transfuse connects to \(remote.absoluteString) (\(source)). At home it uses the local address."
        }
        return "To use the server away from home, set PUBLIC_URL on the server (with HTTPS) or use Tailscale and enter its address here."
    }

    private func saveRemote() {
        remoteError = nil
        do {
            try server.setRemoteAddress(remoteAddress)
        } catch {
            remoteError = error.localizedDescription
            return
        }
        guard let url = server.customRemoteURL else { return }
        checkingRemote = true
        Task {
            defer { checkingRemote = false }
            do {
                let status = try await TransfuseAPI(baseURL: url).status(timeout: 6)
                if let id = server.status?.id, status.id != id {
                    remoteError = "\(url.host() ?? "That address") is a different Diffuse (\(status.name))."
                }
            } catch {
                // Saved anyway: it may only answer from outside the home network.
                remoteError = "Saved, but it doesn't answer from here: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Found on the network

    @ViewBuilder private var nearby: some View {
        Eyebrow(text: "On Your Network", size: 10.5).padding(.top, 10).padding(.bottom, 8)
        VStack(spacing: 0) {
            if discovery.servers.isEmpty {
                HStack(spacing: 10) {
                    if discovery.isDenied {
                        Image(systemName: "wifi.exclamationmark").foregroundStyle(Palette.highlight)
                        Text("Allow Local Network access for Transfuse in Settings › Privacy & Security to find servers automatically.")
                    } else {
                        ProgressView()
                        Text("Looking for Diffuse servers…")
                    }
                }
                .font(.zed(13)).foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15).padding(.vertical, 14)
            }
            ForEach(Array(discovery.servers.enumerated()), id: \.element.id) { index, found in
                Button { choose(found) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "server.rack").foregroundStyle(Palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(found.name).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                            Text([found.version.map { "v\($0)" }, found.requiresPassword ? "Password" : "Open"].compactMap { $0 }.joined(separator: " · "))
                                .font(.zCaption).foregroundStyle(Palette.textTertiary)
                        }
                        Spacer()
                        if resolving == found.id { ProgressView() } else {
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                        }
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12)
                    .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(resolving != nil)
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
        .padding(.bottom, 8)
    }

    /// Fills in a found server's address; servers without a password connect straight away.
    private func choose(_ found: ServerDiscovery.Found) {
        resolving = found.id
        error = nil
        Task {
            defer { resolving = nil }
            do {
                address = try await ServerDiscovery.resolve(found).absoluteString
                if found.requiresPassword { passwordFocused = true } else { connect() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Not connected

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            nearby
            Eyebrow(text: "Address", size: 10.5).padding(.top, 10).padding(.bottom, 8)
            field {
                TextField("nas.local or 192.168.1.20", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .submitLabel(.next)
            }
            Eyebrow(text: "Your Diffuse Account", size: 10.5).padding(.top, 14).padding(.bottom, 8)
            field {
                TextField("Name (empty for the server's password)", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .submitLabel(.next)
            }
            Eyebrow(text: "Password", size: 10.5).padding(.top, 14).padding(.bottom, 8)
            field {
                HStack {
                    Group {
                        if reveal { TextField("If the server has one", text: $password) } else { SecureField("If the server has one", text: $password) }
                    }
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($passwordFocused)
                    .onSubmit(connect)
                    Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityLabel(reveal ? "Hide password" : "Show password")
                }
            }
            if server.state == .needsPassword && error == nil {
                Text("This server needs its password.").font(.zCaption).foregroundStyle(Palette.highlight).padding(.top, 10)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.zed(13)).foregroundStyle(Palette.live)
                    .padding(.top, 12)
            }

            WideButton(title: working ? "Connecting…" : "Connect", systemImage: working ? nil : "link", action: connect)
                .disabled(working || address.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 22)

            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "info.circle").foregroundStyle(Palette.accent)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Run Diffuse on a NAS or an always-on computer. It shows up above when it's on the same network; otherwise enter the address it prints when it starts (port 8000).")
                    Text("docker compose up -d").font(.mono(12)).foregroundStyle(Palette.textPrimary)
                }
                .font(.zed(13)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(Palette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.accent.opacity(0.3), lineWidth: 1))
            .padding(.top, 22)
        }
    }

    private func connect() {
        guard !working else { return }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await server.connect(to: address, username: username.trimmingCharacters(in: .whitespaces), password: password)
                password = ""
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    // MARK: Connected

    private var connected: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupCard {
                infoRow("Server", server.name)
                infoRow(server.isAway ? "Connected away" : "Connected at home", server.route?.absoluteString ?? "")
                infoRow("Version", server.status?.version ?? "–")
                infoRow("Tuners", "\(server.busyTuners) of \(server.tuners) busy")
                infoRow("Channels", "\(server.channels.count)")
                infoRow("Recordings", "\(server.library.count) · \(server.upcoming.count) scheduled")
                if let storage = server.activeStorage {
                    infoRow("Recording to", "\(storage.name) · \(ByteCountFormatter.string(fromByteCount: Int64(storage.freeBytes), countStyle: .file)) free")
                }
            }
            awayFromHome
            NotificationSettingsSection()
            if server.status?.vpnExits == true { VPNExitsSection() }
            HStack(spacing: 12) {
                WideButton(title: "Refresh", systemImage: "arrow.clockwise", prominent: false) {
                    Task { await server.refresh() }
                }
                WideButton(title: "Sign Out", systemImage: "rectangle.portrait.and.arrow.right", prominent: false, tint: Palette.live) {
                    Task { await server.disconnect() }
                }
            }
            .padding(.top, 8)
        }
        .padding(.top, 10)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Palette.textPrimary).lineLimit(1).truncationMode(.middle)
        }
        .font(.zed(14))
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1).opacity(label == "Server" ? 0 : 1) }
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(.zed(15))
            .padding(.horizontal, 15)
            .frame(height: 50)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
    }
}

#Preview {
    ServerConnectView().environment(AppModel())
}
