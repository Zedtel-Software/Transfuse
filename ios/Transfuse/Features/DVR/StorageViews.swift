import SwiftUI

/// Settings › DVR › Recording Storage › Add: a folder on the server (a mounted NAS share), a
/// network or cloud service the server sets up with rclone, or one of the server's existing
/// rclone remotes. The server writes a test file before keeping it.
struct AddServerStorageSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Choice: Hashable {
        case folder, backend(String), remote
    }

    @State private var info: ServerRcloneInfo?
    @State private var choice: Choice = .folder
    @State private var name = ""
    @State private var path = ""
    @State private var folder = ""
    @State private var remote = ""
    @State private var values: [String: String] = [:]
    @State private var use = true
    @State private var working = false
    @State private var failure: String?

    private var server: ServerConnection { model.server }

    private var backend: ServerStorageBackend? {
        guard case .backend(let type) = choice else { return nil }
        return info?.backends.first { $0.type == type }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Storage", selection: $choice) {
                        Text("Folder on the Server").tag(Choice.folder)
                        if let info, info.available {
                            ForEach(info.backends) { Text($0.name).tag(Choice.backend($0.type)) }
                            if !info.remotes.isEmpty { Text("Existing rclone Remote").tag(Choice.remote) }
                        }
                    }
                    TextField("Name", text: $name, prompt: Text(defaultName))
                } footer: {
                    Text(choiceFooter)
                }

                switch choice {
                case .folder:
                    Section {
                        TextField("/mnt/nas/Transfuse", text: $path)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                    } header: {
                        Text("Folder")
                    } footer: {
                        Text("A full path on the server. Mount the share there first (or add it as a Docker volume); recordings are written straight to it.")
                    }
                case .backend:
                    if let backend {
                        Section(backend.name) {
                            ForEach(backend.fields) { field in fieldRow(field) }
                        }
                        Section {
                            TextField(backend.folderHint, text: $folder)
                                .autocorrectionDisabled().textInputAutocapitalization(.never)
                        } header: {
                            Text("Folder")
                        } footer: {
                            Text(folderFooter(backend))
                        }
                    }
                case .remote:
                    Section {
                        Picker("Remote", selection: $remote) {
                            ForEach(info?.remotes ?? [], id: \.self) { Text($0).tag($0) }
                        }
                        TextField("Transfuse", text: $folder)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                    } header: {
                        Text("rclone")
                    } footer: {
                        Text("Remotes from the server's rclone.conf, including ones that sign in through a browser (Google Drive, OneDrive, Dropbox).")
                    }
                }

                Section {
                    Toggle("Record New Shows Here", isOn: $use)
                }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.live) }
                }
            }
            .navigationTitle("Add Storage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else { Button("Add", action: add).disabled(!canAdd) }
                }
            }
            .interactiveDismissDisabled(working)
            .task {
                info = try? await server.rcloneInfo()
                remote = info?.remotes.first ?? ""
            }
            .onChange(of: choice) {
                values = [:]
                folder = ""
                failure = nil
            }
        }
    }

    @ViewBuilder private func fieldRow(_ field: ServerStorageField) -> some View {
        let binding = Binding { values[field.key] ?? "" } set: { values[field.key] = $0 }
        if let options = field.options {
            Picker(field.label, selection: binding) {
                if field.required != true { Text("Default").tag("") }
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
        } else if field.secret == true {
            SecureField(field.label, text: binding, prompt: Text(field.required == true ? "Required" : "Optional"))
        } else {
            TextField(field.label, text: binding, prompt: Text(field.placeholder ?? (field.required == true ? "Required" : "Optional")))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .keyboardType(field.key == "port" ? .numberPad : field.key == "url" ? .URL : .default)
        }
    }

    private var defaultName: String {
        switch choice {
        case .folder: "NAS"
        case .backend: backend?.name.components(separatedBy: " (").first ?? "Cloud"
        case .remote: remote.isEmpty ? "Cloud" : remote
        }
    }

    private var choiceFooter: String {
        if let backend { return backend.description + " The server records locally, then uploads each finished recording." }
        if choice == .remote { return "The server records locally, then uploads each finished recording." }
        if let info, !info.available { return "rclone isn't installed on the server, so only folders can be added. The Docker image includes it." }
        return "Network shares mounted on the server are written to directly."
    }

    private func folderFooter(_ backend: ServerStorageBackend) -> String {
        switch backend.type {
        case "smb": "Start with the share's name, like \(backend.folderHint). Folders are created as needed."
        case "s3", "b2": "Start with the bucket's name, like \(backend.folderHint)."
        default: "Created if it doesn't exist. Leave empty for “Transfuse”."
        }
    }

    private var canAdd: Bool {
        switch choice {
        case .folder: return path.hasPrefix("/")
        case .backend:
            guard let backend else { return false }
            let required = backend.fields.filter { $0.required == true }.allSatisfy { !(values[$0.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            let needsFolder = ["smb", "s3", "b2"].contains(backend.type)
            return required && (!needsFolder || !folder.trimmingCharacters(in: .whitespaces).isEmpty)
        case .remote: return !remote.isEmpty
        }
    }

    private func add() {
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? defaultName : name.trimmingCharacters(in: .whitespaces)
        var new: NewServerStorage
        switch choice {
        case .folder:
            new = NewServerStorage(name: title, kind: "path", path: path.trimmingCharacters(in: .whitespaces))
        case .backend(let type):
            new = NewServerStorage(name: title, kind: "rclone", backend: type, settings: values.filter { !$0.value.isEmpty },
                                   folder: folder.trimmingCharacters(in: .whitespaces))
        case .remote:
            let sub = folder.trimmingCharacters(in: .whitespaces)
            new = NewServerStorage(name: title, kind: "rclone", path: "\(remote):\(sub.isEmpty ? "Transfuse" : sub)")
        }
        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                try await server.addStorage(new, use: use)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
