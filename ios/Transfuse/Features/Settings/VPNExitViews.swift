import SwiftUI
import UniformTypeIdentifiers

/// "Route via" for one stream: Direct or one of the server's VPN exits.
struct ExitPicker: View {
    /// The exit id; nil = direct.
    var selection: String?
    var exits: [ServerExit]
    var label = "Route via"
    var onChange: (String?) -> Void

    private var current: ServerExit? { exits.first { $0.id == selection } }

    var body: some View {
        Menu {
            Picker(label, selection: Binding(get: { selection }, set: { onChange($0) })) {
                Label("Direct", systemImage: "arrow.right").tag(String?.none)
                ForEach(exits) { exit in
                    Text("\(exit.flag) \(exit.name)").tag(Optional(exit.id))
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: current == nil ? "network" : "lock.shield.fill")
                    .foregroundStyle(current == nil ? Palette.textSecondary : Palette.success)
                Text(label).foregroundStyle(Palette.textSecondary)
                Text(current.map { "\($0.flag) \($0.name)" } ?? "Direct").foregroundStyle(Palette.textPrimary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.textTertiary)
            }
            .font(.zed(13.5, .semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(current == nil ? Palette.stroke : Palette.success.opacity(0.45), lineWidth: 1))
        }
        .accessibilityLabel("\(label): \(current?.name ?? "Direct")")
    }
}

/// The server's VPN exits in Settings › Transfuse Server: check where each one comes out, add
/// a WireGuard config or proxy, delete.
struct VPNExitsSection: View {
    @Environment(AppModel.self) private var model
    @State private var checks: [String: Result<ServerExitLocation, Error>] = [:]
    @State private var checking: Set<String> = []
    @State private var adding = false
    @State private var deleting: ServerExit?

    private var server: ServerConnection { model.server }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow(text: "VPN Exits", size: 10.5)
                Spacer()
                Button { adding = true } label: { Label("Add", systemImage: "plus").font(.zed(13, .semibold)) }
            }
            .padding(.top, 8)
            if server.exits.isEmpty {
                Text("Route individual channels, stations and podcasts through a VPN location. Add a WireGuard config from your VPN provider, or the proxy of a Gluetun container running OpenVPN.")
                    .font(.zCaption).foregroundStyle(Palette.textTertiary)
            } else {
                GroupCard {
                    ForEach(Array(server.exits.enumerated()), id: \.element.id) { index, exit in
                        row(exit, first: index == 0)
                    }
                }
                Text("Pick an exit per channel on its info page, and per station or podcast. Several can be in use at once.")
                    .font(.zCaption).foregroundStyle(Palette.textTertiary)
            }
        }
        .sheet(isPresented: $adding) { AddExitSheet() }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Exit", role: .destructive) {
                guard let exit = deleting else { return }
                Task { try? await server.deleteExit(exit.id) }
            }
        } message: {
            Text("Channels using it will play directly.")
        }
    }

    private func row(_ exit: ServerExit, first: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(exit.flag).font(.system(size: 24)).frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(exit.name).font(.zed(15, .semibold)).foregroundStyle(Palette.textPrimary)
                Text([exit.kindLabel, exit.endpoint].compactMap { $0 }.joined(separator: " · "))
                    .font(.zCaption).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.textSecondary)
                let channels = server.channels.filter { $0.exit == exit.id }.count
                if channels > 0 {
                    Text("\(channels) channel\(channels == 1 ? "" : "s")").font(.zCaption).foregroundStyle(Palette.textTertiary)
                }
                switch checks[exit.id] {
                case .success(let location)?:
                    Label("\(ServerExit(id: "", name: "", country: location.country, kind: "").flag) \(location.country) · \(location.ip) · \(location.latencyMs) ms",
                          systemImage: "checkmark.shield.fill")
                        .font(.zCaption).foregroundStyle(Palette.success)
                case .failure(let error)?:
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .font(.zCaption).foregroundStyle(Palette.live).lineLimit(3)
                case nil:
                    EmptyView()
                }
            }
            Spacer(minLength: 8)
            if checking.contains(exit.id) {
                ProgressView().controlSize(.small)
            } else {
                Button("Check") { check(exit) }.font(.zed(13, .semibold)).buttonStyle(.glass)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .top) { if !first { Rectangle().fill(Palette.hairline).frame(height: 1) } }
        .contextMenu {
            Button(role: .destructive) { deleting = exit } label: { Label("Delete Exit", systemImage: "trash") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Check") { check(exit) }
        .accessibilityAction(named: "Delete") { deleting = exit }
    }

    private func check(_ exit: ServerExit) {
        checking.insert(exit.id)
        Task {
            defer { checking.remove(exit.id) }
            do {
                checks[exit.id] = .success(try await server.checkExit(exit.id))
            } catch {
                checks[exit.id] = .failure(error)
            }
        }
    }
}

/// Adds an exit: a WireGuard .conf (pasted or from Files) or a proxy address.
struct AddExitSheet: View {
    enum Kind: String, CaseIterable, Identifiable {
        case wireguard, http, socks5
        var id: String { rawValue }
        var title: String {
            switch self {
            case .wireguard: "WireGuard"
            case .http: "HTTP proxy"
            case .socks5: "SOCKS5"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var country = ""
    @State private var kind: Kind = .wireguard
    @State private var config = ""
    @State private var proxy = ""
    @State private var importing = false
    @State private var saving = false
    @State private var failure: String?

    private var ready: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && (kind == .wireguard ? config.contains("[Peer]") : proxy.contains("://"))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (New York)", text: $name)
                    TextField("Country code (US)", text: $country)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .onChange(of: country) { _, value in country = String(value.uppercased().filter(\.isLetter).prefix(2)) }
                    Picker("Kind", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.title).tag($0) }
                    }
                }
                if kind == .wireguard {
                    Section {
                        TextEditor(text: $config)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(minHeight: 160)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button { importing = true } label: { Label("Import .conf from Files…", systemImage: "doc.badge.plus") }
                    } header: {
                        Text("WireGuard Config")
                    } footer: {
                        Text("Download a WireGuard config for one location from your VPN provider (Mullvad, Proton VPN, IVPN, Surfshark…). The private key stays on your server.")
                    }
                } else {
                    Section {
                        TextField(kind == .http ? "http://gluetun-uk:8888" : "socks5://user:pass@host:1080", text: $proxy)
                            .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    } header: {
                        Text("Proxy Address")
                    } footer: {
                        Text(kind == .http
                             ? "For an OpenVPN location, run a Gluetun container with HTTPPROXY=on next to the server and enter its address."
                             : "Your VPN provider's SOCKS5 proxy. The address must be reachable from the server.")
                    }
                }
                if let failure {
                    Text(failure).font(.zCaption).foregroundStyle(Palette.live)
                }
            }
            .navigationTitle("Add VPN Exit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Add", action: save).disabled(!ready) }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "conf") ?? .plainText, .plainText]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let text = try? String(contentsOf: url, encoding: .utf8) {
                    config = text
                    if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                }
            }
        }
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.server.addExit(NewServerExit(
                    name: name.trimmingCharacters(in: .whitespaces), country: country.isEmpty ? nil : country, kind: kind.rawValue,
                    wireguard: kind == .wireguard ? config : nil, proxyUrl: kind == .wireguard ? nil : proxy.trimmingCharacters(in: .whitespaces)))
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
