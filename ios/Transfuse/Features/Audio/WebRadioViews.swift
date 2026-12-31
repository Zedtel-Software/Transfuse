import SwiftUI

/// The Radio section of the Audio tab: stations you added by their stream links.
struct RadioSection: View {
    @Environment(AppModel.self) private var model
    @State private var editing: WebRadioStation?
    @State private var adding = false
    @State private var deleting: WebRadioStation?

    private var radio: RadioLibrary { model.radio }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let station = model.audio.currentRadio {
                LiveRadioBar(station: station).padding(.horizontal, 20)
            }
            HStack {
                SectionHeader(title: "Your Stations", tag: radio.stations.isEmpty ? nil : "\(radio.stations.count)")
                Button { adding = true } label: { Label("Add Station", systemImage: "plus").font(.zed(13.5, .semibold)) }
                    .buttonStyle(.glass)
            }
            .padding(.horizontal, 20)

            if radio.stations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add a station by its stream link").font(.zed(18, .bold)).foregroundStyle(Palette.textPrimary)
                    Text("Paste the address of an Icecast or SHOUTcast stream, a .pls or .m3u playlist, or an HLS .m3u8. Stations' websites usually list it under “Listen” or “Stream URL”.")
                        .font(.zed(14)).foregroundStyle(Palette.textSecondary)
                    Button { adding = true } label: { Label("Add Station", systemImage: "plus") }
                        .buttonStyle(.glassProminent).padding(.top, 6)
                }
                .padding(.horizontal, 20)
            } else {
                let groups = RadioSectionKind.allCases.map { kind in (kind, radio.stations.filter { RadioSectionKind($0.kind) == kind }) }
                    .filter { !$0.1.isEmpty }
                ForEach(groups, id: \.0) { kind, stations in
                    if groups.count > 1 || kind != .web {
                        Text(kind.title).font(.zed(18, .bold)).foregroundStyle(Palette.textPrimary).padding(.horizontal, 20)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                    ForEach(stations) { station in
                        WebStationRow(station: station)
                            .contentShape(Rectangle())
                            .onTapGesture { tap(station) }
                            .contextMenu {
                                Button { editing = station } label: { Label("Edit Station", systemImage: "pencil") }
                                if !model.server.exits.isEmpty {
                                    Menu {
                                        Picker("Route via", selection: Binding(get: { station.exit }, set: { radio.setExit($0, for: station) })) {
                                            Text("Direct").tag(String?.none)
                                            ForEach(model.server.exits) { exit in
                                                Text("\(exit.flag) \(exit.name)").tag(Optional(exit.id))
                                            }
                                        }
                                    } label: { Label("Route via", systemImage: "lock.shield") }
                                }
                                Button(role: .destructive) { deleting = station } label: { Label("Delete Station", systemImage: "trash") }
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint(model.audio.currentRadio?.id == station.id ? "Pauses or resumes" : "Plays the station")
                    }
                }
                    .padding(.horizontal, 20)
                }
            }
        }
        .task(id: radio.stations.count) { await radio.findArtwork() }
        .sheet(isPresented: $adding) { StationEditor(station: nil) }
        .sheet(item: $editing) { StationEditor(station: $0) }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Station", role: .destructive) {
                if let station = deleting {
                    if model.audio.currentRadio?.id == station.id { model.audio.stop() }
                    radio.delete(station)
                }
            }
        }
    }

    private func tap(_ station: WebRadioStation) {
        if model.audio.currentRadio?.id == station.id {
            model.audio.toggle()
        } else {
            model.playRadio(station)
        }
    }
}

struct WebStationRow: View {
    var station: WebRadioStation

    @Environment(AppModel.self) private var model

    private var playing: Bool { model.audio.currentRadio?.id == station.id }
    private var exit: ServerExit? { model.server.vpnExit(station.exit) }

    var body: some View {
        HStack(spacing: 14) {
            RemoteArtwork(url: model.radio.artworkURL(station), cornerRadius: 14, hue: JellyfinConnection.hue(station.name))
                .frame(width: 60, height: 60)
                .overlay { if station.artwork == nil { Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 22)).foregroundStyle(.white) } }
            VStack(alignment: .leading, spacing: 3) {
                Text(station.name).font(.zed(15, .bold)).lineLimit(1).foregroundStyle(playing ? Palette.accent : Palette.textPrimary)
                Text([station.genre.isEmpty ? nil : station.genre, station.streamURL.host].compactMap { $0 }.joined(separator: " · "))
                    .font(.zCaption).lineLimit(1).foregroundStyle(Palette.textSecondary)
                HStack(spacing: 8) {
                    if playing {
                        LiveBadge(compact: true)
                        if let title = model.audio.streamTitle {
                            Text(title).font(.zed(11.5, .medium)).lineLimit(1).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    if station.exit != nil {
                        Label(exit.map { "\($0.flag) \($0.name)" } ?? "VPN exit missing", systemImage: "lock.shield.fill")
                            .font(.zed(11, .semibold)).lineLimit(1)
                            .foregroundStyle(exit == nil ? Palette.live : Palette.success)
                    }
                }
                .padding(.top, 3)
            }
            Spacer(minLength: 0)
            Image(systemName: playing && model.audio.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.primaryButtonText)
                .frame(width: 44, height: 44)
                .background(Palette.primaryButtonFill, in: Circle())
                .accessibilityHidden(true)
        }
        .padding(15)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(playing ? Palette.accent.opacity(0.5) : Palette.stroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// The station playing now: name, the song from the stream's metadata, waveform, play / stop.
struct LiveRadioBar: View {
    var station: WebRadioStation

    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            RemoteArtwork(url: model.radio.artworkURL(station), cornerRadius: 12, hue: JellyfinConnection.hue(station.name)).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(station.name).font(.zed(15, .bold)).lineLimit(1)
                    LiveBadge(compact: true)
                }
                Text(model.audio.streamTitle.map { "Now: \($0)" } ?? (model.audio.isLoading ? "Tuning…" : "On air"))
                    .font(.zed(12.5)).lineLimit(1).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 8)
            if model.audio.isPlaying { Waveform(tint: Palette.highlight, bars: 8, height: 34).frame(maxWidth: 80) }
            Button { model.audio.toggle() } label: {
                Image(systemName: model.audio.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Palette.primaryButtonText)
                    .frame(width: 52, height: 52)
                    .background(Palette.primaryButtonFill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.audio.isPlaying ? "Pause" : "Play")
        }
        .foregroundStyle(Palette.textPrimary)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { model.showsAudioPlayer = true }
    }
}

/// Adds or edits a station: name, stream link, genre, artwork link, VPN route.
struct StationEditor: View {
    var station: WebRadioStation?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""
    @State private var genre = ""
    @State private var artwork = ""
    @State private var exit: String?
    @State private var saving = false
    @State private var failure: String?
    @State private var source = Source.direct
    @State private var provided: [ServerStation]?

    private enum Source: String, CaseIterable { case diffuse = "Diffuse", direct = "Direct URL" }

    var body: some View {
        NavigationStack {
            Form {
                if station == nil {
                    Picker("Source", selection: $source) {
                        ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                if source == .diffuse {
                    diffuseStations
                } else {
                Section {
                    TextField("https://stream.example.fm/live.mp3", text: $link)
                        .keyboardType(.URL).textContentType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                } header: {
                    Text("Stream Link")
                } footer: {
                    Text("Icecast / SHOUTcast streams, .pls and .m3u playlists, and HLS (.m3u8) all work. A radio site that publishes its station list adds them all.")
                }
                Section("Station") {
                    TextField("Name (read from the playlist when empty)", text: $name)
                    TextField("Genre", text: $genre)
                    TextField("Logo image link (optional)", text: $artwork)
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                if !model.server.exits.isEmpty {
                    Section {
                        Picker("Route via", selection: $exit) {
                            Text("Direct").tag(String?.none)
                            ForEach(model.server.exits) { Text("\($0.flag) \($0.name)").tag(Optional($0.id)) }
                        }
                    } footer: {
                        Text("Listen through one of your Diffuse server's VPN exits, e.g. for a station that only streams in its own country.")
                    }
                }
                }
                if let failure {
                    Text(failure).font(.zCaption).foregroundStyle(Palette.live)
                }
            }
            .navigationTitle(station == nil ? "Add Station" : "Edit Station")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if source == .diffuse { EmptyView() } else if saving { ProgressView() } else { Button(station == nil ? "Add" : "Save", action: save).disabled(RadioLibrary.link(from: link) == nil) }
                }
            }
            .task(id: source) {
                if source == .diffuse, model.server.isConnected { provided = await model.server.radioStations() }
            }
            .onAppear {
                guard let station else { return }
                name = station.name
                link = station.streamURL.absoluteString
                genre = station.genre
                artwork = station.artwork?.absoluteString ?? ""
                exit = station.exit
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var diffuseStations: some View {
        if !model.server.isConnected {
            Text("Connect a Diffuse server in Settings to use its stations.")
        } else if let provided {
            if provided.isEmpty {
                Text("This Diffuse server has no radio stations set up.")
            } else {
                Section {
                    Button("Add All \(provided.count)") {
                        for item in provided { model.radio.keep(name: item.name, genre: item.genre, url: item.url, kind: item.kind) }
                        dismiss()
                    }
                }
                ForEach(RadioSectionKind.allCases) { kind in
                    let listed = provided.filter { RadioSectionKind($0.kind) == kind }
                    if !listed.isEmpty {
                        Section(kind.title) {
                            ForEach(listed) { item in
                                Button {
                                    let added = model.radio.keep(name: item.name, genre: item.genre, url: item.url, kind: item.kind)
                                    dismiss()
                                    model.playRadio(added)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(item.name).foregroundStyle(Palette.textPrimary)
                                        if !item.genre.isEmpty { Text(item.genre).font(.zCaption).foregroundStyle(Palette.textSecondary) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            ProgressView()
        }
    }

    private func save() {
        let art = RadioStreams.httpURL(artwork)
        if var station {
            guard let url = RadioLibrary.link(from: link) else { return }
            station.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? station.name : name.trimmingCharacters(in: .whitespaces)
            station.streamURL = url
            station.genre = genre
            station.artwork = art
            station.exit = exit
            model.radio.update(station)
            dismiss()
            return
        }
        saving = true
        Task {
            defer { saving = false }
            if await model.radio.addDirectory(link) != nil {
                dismiss()
                return
            }
            do {
                var added = try await model.radio.add(name: name, address: link, genre: genre, exit: exit)
                if let art {
                    added.artwork = art
                    model.radio.update(added)
                }
                dismiss()
                model.playRadio(added)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
