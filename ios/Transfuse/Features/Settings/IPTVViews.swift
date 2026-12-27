import SwiftUI

/// Live TV from an M3U playlist and an XMLTV guide.
struct IPTVSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var playlist = ""
    @State private var guide = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("M3U playlist") {
                    TextField("https://…/channels.m3u", text: $playlist)
                }
                Section {
                    TextField("https://…/xmltv.xml", text: $guide)
                } header: {
                    Text("XMLTV guide")
                } footer: {
                    Text("Leave empty to use the guide the playlist names.")
                }
                if model.iptv.isConfigured {
                    Section {
                        Text(model.iptv.summary)
                        Button("Reload") {
                            Task {
                                await model.iptv.refresh()
                                model.iptv.rebuildLineup()
                            }
                        }
                        .disabled(model.iptv.loading)
                        Button("Remove", role: .destructive) {
                            playlist = ""
                            guide = ""
                            save()
                        }
                    }
                }
            }
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("IPTV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                CloseToolbar { dismiss() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(model.iptv.loading || playlist.isEmpty)
                }
            }
            .onAppear {
                playlist = model.iptv.playlistAddress
                guide = model.iptv.guideAddress
            }
        }
    }

    private func save() {
        Task {
            await model.iptv.configure(playlist: playlist, guide: guide)
            model.iptv.rebuildLineup()
        }
    }
}
