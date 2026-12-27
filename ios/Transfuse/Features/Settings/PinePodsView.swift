import SwiftUI

/// Share subscriptions and positions with a PinePods server.
struct PinePodsSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://podcasts.example.com", text: $address)
                        .keyboardType(.URL)
                    SecureField("API key", text: $key)
                } header: {
                    Text("Server")
                } footer: {
                    Text("Make a key in PinePods under Settings, API Keys.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                if model.pinepods.isConfigured {
                    Section {
                        Text(model.pinepods.syncing ? "Syncing…" : model.pinepods.status.isEmpty ? "Connected" : model.pinepods.status)
                        Button("Sync Now") { Task { await model.pinepods.sync(model.podcasts) } }
                            .disabled(model.pinepods.syncing)
                        Button("Disconnect", role: .destructive) {
                            model.pinepods.disconnect(model.podcasts)
                            key = ""
                        }
                    }
                }
            }
            .navigationTitle("PinePods")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseToolbar { dismiss() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await model.pinepods.connect(address: address, key: key, library: model.podcasts) }
                    }
                    .disabled(address.isEmpty || key.isEmpty || model.pinepods.syncing)
                }
            }
            .onAppear { address = model.pinepods.address }
        }
    }
}
